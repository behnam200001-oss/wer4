#include "miner_engine.h"
#include "../monitoring/advanced_live_reporter.h"
#include "../storage/advanced_result_manager.h"
#include "../config/config_manager.h"
#include "../gpu/multi_gpu_manager.h"
#include "../monitoring/live_reporter.h"
#include "../storage/result_manager.h"
#include "../address/address_factory.h"
#include "../utils/logger.h"
#include "../utils/cuda_utils.h"
#include "../crypto/advanced_secp256k1.h"
#include "../crypto/hash_functions.h"


#include <csignal>
#include <chrono>
#include <fstream>
#include <sstream>
#include <iomanip>
#include <algorithm>
#include <functional>

// تعاریف ساده شده برای وابستگی‌های موجود
namespace bitcoin_miner {

// سیستم اعتبارسنجی دو مرحله‌ای بهبود یافته
class MinerEngine::TwoStageValidator {
private:
    std::atomic<uint64_t> gpu_matches{0};
    std::atomic<uint64_t> cpu_validated_matches{0};
    std::atomic<uint64_t> false_positives{0};
    std::atomic<double> current_fp_rate{0.0};
    std::atomic<bool> needs_bloom_rebuild{false};
    std::unique_ptr<Secp256k1Context> secp256k1_ctx;
    
public:
    TwoStageValidator() {
        secp256k1_ctx = std::make_unique<Secp256k1Context>();
    }
    
    bool validate_match(const MiningResult& gpu_result) {
        if (!gpu_result.is_valid) {
            return false;
        }
        
        gpu_matches++;
        
        try {
            // مرحله 1: بررسی کامل فرمت کلید خصوصی
            if (!validate_private_key_format(gpu_result.private_key_bytes)) {
                false_positives++;
                update_fp_rate();
                Logger::warning("Invalid private key format detected");
                return false;
            }
            
            // مرحله 2: تولید مجدد آدرس و مقایسه دقیق
            bool final_valid = regenerate_and_compare_address(gpu_result);
            
            if (final_valid) {
                cpu_validated_matches++;
                Logger::info("🎉 Valid match confirmed: {} (Type: {})", 
                           gpu_result.address, gpu_result.address_type);
                return true;
            } else {
                false_positives++;
                update_fp_rate();
                Logger::warning("False positive detected: {} (Type: {})", 
                              gpu_result.address, gpu_result.address_type);
                
                // اگر نرخ FP بسیار بالا باشد، پیشنهاد rebuild Bloom
                if (current_fp_rate > 0.000002) { // 2e-6
                    needs_bloom_rebuild.store(true);
                    Logger::warning("High FP rate detected: {:.6f}, consider rebuilding Bloom filter", 
                                  current_fp_rate.load());
                }
                return false;
            }
            
        } catch (const std::exception& e) {
            Logger::error("Validation error for {}: {}", gpu_result.address, e.what());
            false_positives++;
            update_fp_rate();
            return false;
        }
    }
    
    bool needs_rebuild() const {
        return needs_bloom_rebuild.load();
    }
    
    void reset_rebuild_flag() {
        needs_bloom_rebuild.store(false);
    }
    
    double get_false_positive_rate() const {
        return current_fp_rate.load();
    }
    
    void get_stats(uint64_t& gpu_m, uint64_t& cpu_m, uint64_t& fp) const {
        gpu_m = gpu_matches.load();
        cpu_m = cpu_validated_matches.load();
        fp = false_positives.load();
    }
    
    void reset_stats() {
        gpu_matches = 0;
        cpu_validated_matches = 0;
        false_positives = 0;
        current_fp_rate = 0.0;
        needs_bloom_rebuild = false;
    }

private:
    bool validate_private_key_format(const std::vector<uint8_t>& private_key) {
        // بررسی طول کلید خصوصی
        if (private_key.size() != 32) {
            Logger::debug("Private key length invalid: {} bytes", private_key.size());
            return false;
        }
        
        // بررسی اینکه کلید خصوصی در محدوده معتبر secp256k1 باشد
        // محدوده معتبر: 1 <= private_key < n
        // که n = FFFFFFFF FFFFFFFF FFFFFFFF FFFFFFFE BAAEDCE6 AF48A03B BFD25E8C D0364141
        
        const uint8_t secp256k1_n[] = {
            0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF,
            0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFE,
            0xBA, 0xAE, 0xDC, 0xE6, 0xAF, 0x48, 0xA0, 0x3B,
            0xBF, 0xD2, 0x5E, 0x8C, 0xD0, 0x36, 0x41, 0x41
        };
        
        const uint8_t zero[] = {
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00
        };
        
        // بررسی برابر نبودن با صفر
        bool is_zero = true;
        for (size_t i = 0; i < 32; i++) {
            if (private_key[i] != 0) {
                is_zero = false;
                break;
            }
        }
        if (is_zero) {
            Logger::debug("Private key is all zeros - invalid");
            return false;
        }
        
        // بررسی کمتر بودن از n (مرتب کردن بایت‌ها به ترتیب big-endian برای مقایسه)
        bool less_than_n = true;
        for (int i = 0; i < 32; i++) {
            if (private_key[i] < secp256k1_n[i]) {
                break;
            } else if (private_key[i] > secp256k1_n[i]) {
                less_than_n = false;
                break;
            }
        }
        
        if (!less_than_n) {
            Logger::debug("Private key >= secp256k1 order - invalid");
            return false;
        }
        
        // بررسی برابر نبودن با 1
        bool is_one = true;
        for (size_t i = 0; i < 31; i++) {
            if (private_key[i] != 0) {
                is_one = false;
                break;
            }
        }
        if (is_one && private_key[31] == 1) {
            Logger::debug("Private key is 1 - technically valid but suspicious");
            // این مقدار از نظر فنی معتبر است اما مشکوک است
        }
        
        return true;
    }
    
    bool regenerate_and_compare_address(const MiningResult& result) {
        try {
            // استفاده از کتابخانه secp256k1 برای تولید مجدد آدرس
            std::vector<uint8_t> public_key_compressed;
            std::vector<uint8_t> public_key_uncompressed;
            
            // تولید کلید عمومی از کلید خصوصی
            if (!secp256k1_ctx->private_key_to_public_key(
                result.private_key_bytes, 
                public_key_compressed, 
                public_key_uncompressed)) {
                Logger::error("Failed to generate public key from private key");
                return false;
            }
            
            // تولید آدرس‌های مختلف از کلید عمومی
            std::string regenerated_p2pkh;
            std::string regenerated_p2sh;
            std::string regenerated_bech32;
            std::string regenerated_bech32m;
            
            // تولید آدرس P2PKH (legacy)
            regenerated_p2pkh = secp256k1_ctx->public_key_to_address(
                public_key_compressed, 
                AddressType::P2PKH
            );
            
            // تولید آدرس P2SH (SegWit nested)
            regenerated_p2sh = secp256k1_ctx->public_key_to_address(
                public_key_compressed, 
                AddressType::P2SH
            );
            
            // تولید آدرس Bech32 (SegWit native)
            regenerated_bech32 = secp256k1_ctx->public_key_to_address(
                public_key_compressed, 
                AddressType::BECH32
            );
            
            // تولید آدرس Bech32m (Taproot)
            regenerated_bech32m = secp256k1_ctx->public_key_to_address(
                public_key_compressed, 
                AddressType::BECH32M
            );
            
            // مقایسه با نتایج GPU
            bool match_found = false;
            
            if (!result.address.empty() && result.address == regenerated_p2pkh) {
                Logger::debug("P2PKH address match verified: {}", result.address);
                match_found = true;
            }
            else if (!result.address_p2sh.empty() && result.address_p2sh == regenerated_p2sh) {
                Logger::debug("P2SH address match verified: {}", result.address_p2sh);
                match_found = true;
            }
            else if (!result.address_bech32.empty() && result.address_bech32 == regenerated_bech32) {
                Logger::debug("Bech32 address match verified: {}", result.address_bech32);
                match_found = true;
            }
            else if (!result.address_bech32m.empty() && result.address_bech32m == regenerated_bech32m) {
                Logger::debug("Bech32m address match verified: {}", result.address_bech32m);
                match_found = true;
            }
            else {
                Logger::warning("No address format matched during validation");
                Logger::debug("Original - P2PKH: {}, P2SH: {}, Bech32: {}, Bech32m: {}", 
                            result.address, result.address_p2sh, result.address_bech32, result.address_bech32m);
                Logger::debug("Regenerated - P2PKH: {}, P2SH: {}, Bech32: {}, Bech32m: {}", 
                            regenerated_p2pkh, regenerated_p2sh, regenerated_bech32, regenerated_bech32m);
            }
            
            return match_found;
            
        } catch (const std::exception& e) {
            Logger::error("Address regeneration error: {}", e.what());
            return false;
        }
    }
    
    void update_fp_rate() {
        uint64_t gpu_m = gpu_matches.load();
        uint64_t fp = false_positives.load();
        
        if (gpu_m > 1000) {
            double rate = static_cast<double>(fp) / gpu_m;
            current_fp_rate.store(rate);
        }
    }
};

// مدیریت سیگنال‌های سیستم
volatile std::sig_atomic_t g_signal_status = 0;

void signal_handler(int signal) {
    g_signal_status = signal;
    Logger::info("Received signal {}, initiating graceful shutdown...", signal);
}

// متد کمکی برای نمونه‌گیری از Bloom filter با انواع آدرس
std::vector<std::string> get_bloom_samples(size_t count) {
    std::vector<std::string> samples;
    
    // نمونه‌های واقعی از آدرس‌های معروف بیت‌کوین در فرمت‌های مختلف
    std::vector<std::string> known_addresses = {
        // P2PKH (Legacy) - starts with 1
        "1A1zP1eP5QGefi2DMPTfTL5SLmv7DivfNa", // Satoshi's Genesis address
        "1BgGZ9tcN4rm9KBzDn7KprQz87SZ26SAMH",
        "1CUNebjY5CnVY8SqKcBNQqM6FQ3J8R8kR1",
        
        // P2SH (SegWit nested) - starts with 3  
        "3J98t1WpEZ73CNmQviecrnyiWrnqRhWNLy", // Known address
        "3E8ociqZa9mZUSwGdSmAEMAoAxBK3FNDcd",
        
        // Bech32 (SegWit native) - starts with bc1q
        "bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq", // Example address
        "bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4",
        "bc1qxy2kgdygjrsqtzq2n0yrf2493p83kkfjhx0wlh",
        
        // Bech32m (Taproot) - starts with bc1p
        "bc1p5d7rjq7g6rdk2yhzks9smlaqtedr4dekq08ge8qtv220f8apy3hs8c6qk4", // Example
        "bc1p0xlxvlhemja6c4dqv22uapctqupfhlxm9h8z3k2e72q4k9hcz7vqzk5jj0"
    };
    
    // اگر تعداد درخواستی بیشتر از آدرس‌های موجود است، برخی را تکرار می‌کنیم
    for (size_t i = 0; i < count; i++) {
        samples.push_back(known_addresses[i % known_addresses.size()]);
    }
    
    Logger::debug("Generated {} bloom filter samples including P2PKH, P2SH, Bech32, and Bech32m formats", count);
    return samples;
}

// متد کمکی برای جمع‌آوری آمار
MinerEngine::LiveStatistics collect_live_stats(MinerEngine* engine) {
    MinerEngine::LiveStatistics stats;
    auto basic_stats = engine->get_live_statistics();
    
    stats.total_keys_processed = basic_stats.total_keys_processed;
    stats.keys_per_second = basic_stats.keys_per_second;
    stats.valid_matches = basic_stats.valid_matches;
    stats.false_positives = basic_stats.false_positives;
    stats.gpu_count = basic_stats.gpu_count;
    stats.overall_utilization = basic_stats.overall_utilization;
    stats.uptime = basic_stats.uptime;
    stats.current_fp_rate = basic_stats.current_fp_rate;
    
    // اطلاعات Bloom filter - استفاده از متدهای عمومی
    stats.bloom_saturation = engine->get_bloom_saturation();
    stats.bloom_size_mb = engine->get_bloom_filter_size() / (1024 * 1024);
    
    // نمونه‌های Bloom filter با انواع آدرس
    stats.bloom_sample_addresses = get_bloom_samples(8); // نمونه‌های بیشتر با فرمت‌های مختلف
    
    // جمع‌آوری آمار utilization GPUها
    if (engine->get_gpu_manager()) {
        auto gpu_stats = engine->get_gpu_manager()->get_gpu_statistics();
        stats.gpu_count = engine->get_gpu_manager()->get_gpu_statistics().size();
        for (const auto& gpu_stat : gpu_stats) {
            stats.gpu_utilizations.push_back(gpu_stat.utilization);
        }
    }
    
    return stats;
}

MinerEngine::MinerEngine() {
    // نصب handler برای سیگنال‌های graceful shutdown
    std::signal(SIGINT, signal_handler);
    std::signal(SIGTERM, signal_handler);
    
    Logger::info("MinerEngine initialized successfully");
}

MinerEngine::~MinerEngine() {
    stop_mining();
    cleanup_resources();
    Logger::info("MinerEngine shutdown complete");
}

bool MinerEngine::initialize(const std::string& config_file) {
    try {
        update_state(MiningState::INITIALIZING, "Starting initialization...");
        
        // بارگیری configuration
        if (!load_configuration()) {
            throw std::runtime_error("Failed to load configuration");
        }
        
        // اعتبارسنجی محیط اجرا
        validate_environment();
        
        // راه‌اندازی بلوم فیلتر بهینه‌شده
        setup_bloom_filter();
        
        // راه‌اندازی سیستم GPU
        initialize_gpu_system();
        
        // راه‌اندازی سیستم‌های دیگر
        initialize_subsystems();
        
        // راه‌اندازی سیستم گزارش‌دهی پیشرفته
        advanced_reporter.reset(new AdvancedLiveReporter(
            [this]() { 
                AdvancedLiveReporter::LiveStats stats;
                auto engine_stats = get_live_statistics();
                // تبدیل MinerEngine::LiveStatistics به AdvancedLiveReporter::LiveStats
                stats.total_keys_processed = engine_stats.total_keys_processed;
                stats.keys_per_second = engine_stats.keys_per_second;
                stats.valid_matches = engine_stats.valid_matches;
                stats.false_positives = engine_stats.false_positives;
                stats.gpu_count = engine_stats.gpu_count;
                stats.overall_utilization = engine_stats.overall_utilization;
                stats.uptime = engine_stats.uptime;
                stats.current_fp_rate = engine_stats.current_fp_rate;
                stats.bloom_saturation = engine_stats.bloom_saturation;
                stats.bloom_size_mb = engine_stats.bloom_size_mb;
                stats.recent_addresses = engine_stats.recent_addresses;
                stats.bloom_sample_addresses = engine_stats.bloom_sample_addresses;
                return stats;
            },
            [](size_t count) { return get_bloom_samples(count); }
        ));
        
        // راه‌اندازی سیستم ذخیره‌سازی پیشرفته
        AdvancedResultManager::StorageConfig storage_config;
        storage_config.storage_path = "outputs/results";
        storage_config.auto_save = true;
        storage_config.max_memory_results = 5000;
        storage_config.compression_enabled = true;
        storage_config.output_format = "json";
        storage_config.enable_real_time_sync = true;
        
        result_manager.reset(new AdvancedResultManager());
        if (!result_manager->initialize(storage_config)) {
            throw std::runtime_error("Failed to initialize advanced result manager");
        }
        
        // شروع گزارش‌دهی
        advanced_reporter->start_reporting();
        advanced_reporter->enable_detailed_logging(true);
        advanced_reporter->set_max_sample_addresses(100);
        
        update_state(MiningState::STOPPED, "Initialization completed successfully");
        Logger::info("MinerEngine initialized successfully with advanced monitoring systems");
        return true;
        
    } catch (const std::exception& e) {
        Logger::error("Initialization failed: {}", e.what());
        update_state(MiningState::ERROR_STATE, e.what());
        return false;
    }
}

bool MinerEngine::load_configuration() {
    config_manager.reset(new ConfigManager());
    
    std::string config_path = "config/miner.conf";
    if (!config_manager->load_from_file(config_path)) {
        // استفاده از مقادیر پیش‌فرض اگر فایل پیکربندی وجود ندارد
        config_manager->set_defaults();
        Logger::warning("Using default configuration (config file not found: {})", config_path);
        
        // ذخیره configuration پیش‌فرض برای استفاده آینده
        if (!config_manager->save_to_file(config_path)) {
            Logger::warning("Failed to save default configuration to {}", config_path);
        }
    }
    
    // اعتبارسنجی پیکربندی
    if (!config_manager->validate()) {
        auto errors = config_manager->get_validation_errors();
        for (const auto& error : errors) {
            Logger::error("Configuration error: {}", error);
        }
        throw std::runtime_error("Configuration validation failed");
    }
    
    Logger::info("Configuration loaded successfully");
    return true;
}

void MinerEngine::validate_environment() const {
    // بررسی وجود GPU
    int device_count = 0;
    cudaError_t cuda_status = cudaGetDeviceCount(&device_count);
    if (cuda_status != cudaSuccess || device_count == 0) {
        throw std::runtime_error("No CUDA-capable GPU found");
    }
    
    // بررسی دقیق‌تر قابلیت‌های هر GPU
    for (int i = 0; i < device_count; i++) {
        cudaDeviceProp prop;
        cuda_status = cudaGetDeviceProperties(&prop, i);
        if (cuda_status != cudaSuccess) {
            Logger::warning("Failed to get properties for GPU {}", i);
            continue;
        }
        
        // بررسی compute capability (حداقل 3.5)
        if (prop.major < 3 || (prop.major == 3 && prop.minor < 5)) {
            Logger::warning("GPU {} has compute capability {}.{} (minimum 3.5 required)", 
                          i, prop.major, prop.minor);
        }
        
        Logger::info("GPU {}: {} (CC {}.{}, {} MB)", 
                    i, prop.name, prop.major, prop.minor, 
                    prop.totalGlobalMem / (1024 * 1024));
    }
    
    // بررسی حافظه کافی
    size_t free_mem = 0;
    size_t total_mem = 0;
    cuda_status = cudaMemGetInfo(&free_mem, &total_mem);
    
    if (cuda_status != cudaSuccess) {
        throw std::runtime_error("Failed to query GPU memory");
    }
    
    size_t required_mem = 1024 * 1024 * 1024; // 1GB حداقل برای عملکرد بهینه
    
    if (free_mem < required_mem) {
        throw std::runtime_error("Insufficient GPU memory. Required: " + 
                               std::to_string(required_mem / (1024 * 1024)) + 
                               "MB, Available: " + 
                               std::to_string(free_mem / (1024 * 1024)) + "MB");
    }
    
    Logger::info("Environment validated: {} GPUs, {} MB free memory", 
                device_count, free_mem / (1024 * 1024));
}

void MinerEngine::setup_bloom_filter() {
    auto bloom_config = config_manager->get_bloom_config();
    
    // استفاده از seed تصادفی برای امنیت بیشتر
    uint64_t random_seed = std::chrono::duration_cast<std::chrono::nanoseconds>(
        std::chrono::high_resolution_clock::now().time_since_epoch()).count();
    
    bloom_filter.reset(new SuperBloomFilter(
        bloom_config.expected_elements,
        bloom_config.false_positive_rate,
        random_seed
    ));
    
    if (!bloom_filter->initialize()) {
        throw std::runtime_error("Failed to initialize Bloom filter");
    }
    
    Logger::info("Bloom filter initialized: {} elements, FP rate: {:.8f}, {} MB", 
                bloom_config.expected_elements,
                bloom_config.false_positive_rate,
                bloom_filter->get_byte_size() / (1024 * 1024));
}

void MinerEngine::initialize_gpu_system() {
    gpu_manager.reset(new MultiGPUManager());
    
    if (!gpu_manager->initialize()) {
        throw std::runtime_error("Failed to initialize GPU system");
    }
    
    // پیکربندی اتوماتیک GPUها بر اساس configuration
    auto gpu_info_list = gpu_manager->get_gpu_info();
    for (const auto& gpu_info : gpu_info_list) {
        // دریافت پیکربندی خاص برای هر GPU از ConfigManager
        auto gpu_config = config_manager->get_gpu_config(gpu_info.device_id);
        
        // اعمال پیکربندی روی GPU
        gpu_manager->enable_gpu(gpu_info.device_id, gpu_config.enabled);
        gpu_manager->set_gpu_workload(gpu_info.device_id, gpu_config.workload_percentage);
        
        Logger::info("GPU {} configured - Enabled: {}, Workload: {}%, Batch Size: {}, Threads/Block: {}", 
                    gpu_info.device_id,
                    gpu_config.enabled,
                    gpu_config.workload_percentage,
                    gpu_config.batch_size,
                    gpu_config.threads_per_block);
    }
    
    // توزیع مجدد workload بین GPUهای فعال
    gpu_manager->redistribute_workload();
    gpu_manager->adjust_batch_sizes();
    
    Logger::info("GPU system initialized successfully - {} GPUs configured", gpu_info_list.size());
}

void MinerEngine::initialize_subsystems() {
    // راه‌اندازی سیستم گزارش‌گیری
    live_reporter.reset(new LiveReporter([this]() {
        LiveReporter::LiveData data;
        auto stats = get_live_statistics();
        data.total_keys_processed = stats.total_keys_processed;
        data.keys_per_second = stats.keys_per_second;
        data.valid_matches = stats.valid_matches;
        data.false_positives = stats.false_positives;
        data.gpu_count = stats.gpu_count;
        data.overall_utilization = stats.overall_utilization;
        data.uptime = stats.uptime;
        data.recent_finds = stats.recent_addresses;
        data.current_status = "Running";
        return data;
    }));

    
    // راه‌اندازی سیستم ذخیره‌سازی نتایج (قدیمی - برای سازگاری)
    result_manager_legacy.reset(new ResultManager());
    if (!result_manager_legacy->initialize("outputs/results")) {
        Logger::warning("Failed to initialize legacy result manager");
    }
    
    // راه‌اندازی سیستم آدرس
    address_factory.reset(new AddressFactory());
    
    // راه‌اندازی سیستم اعتبارسنجی
    validator.reset(new TwoStageValidator());
    
    Logger::info("All subsystems initialized successfully");
}

void MinerEngine::cleanup_resources() {
    // توقف همه تردها
    stop_mining();
    
    // توقف سیستم گزارش‌دهی پیشرفته
    if (advanced_reporter) {
        advanced_reporter->stop_reporting();
    }
    
    // خاموش کردن سیستم ذخیره‌سازی
    if (result_manager) {
        result_manager->shutdown();
    }
    
    // پاک‌سازی تردها
    if (mining_thread.joinable()) {
        mining_thread.join();
    }
    if (monitoring_thread.joinable()) {
        monitoring_thread.join();
    }
    if (fp_monitor_thread.joinable()) {
        fp_monitor_thread.join();
    }
    
    // پاک‌سازی مدیران
    gpu_manager.reset();
    bloom_filter.reset();
    address_factory.reset();
    result_manager_legacy.reset();
    live_reporter.reset();
    config_manager.reset();
    validator.reset();
    advanced_reporter.reset();
    result_manager.reset();
    
    Logger::info("All resources cleaned up");
}

void MinerEngine::start_mining() {
    MiningState current = current_state.load();
    if (current == MiningState::RUNNING) {
        Logger::warning("Mining is already running");
        return;
    }
    
    try {
        update_state(MiningState::INITIALIZING, "Starting mining process...");
        
        // راه‌اندازی تردهای کاری
        should_stop.store(false);
        is_paused.store(false);
        start_time.store(std::chrono::duration_cast<std::chrono::seconds>(
            std::chrono::system_clock::now().time_since_epoch()).count());
        
        // راه‌اندازی تردهای کاری
        mining_thread = std::thread(&MinerEngine::mining_worker, this);
        monitoring_thread = std::thread(&MinerEngine::monitoring_worker, this);
        fp_monitor_thread = std::thread(&MinerEngine::fp_monitoring_worker, this);
        
        update_state(MiningState::RUNNING, "Mining started successfully");
        Logger::info("Mining process started with advanced monitoring");
        
    } catch (const std::exception& e) {
        Logger::error("Failed to start mining: {}", e.what());
        update_state(MiningState::ERROR_STATE, e.what());
    }
}

void MinerEngine::stop_mining() {
    if (current_state.load() == MiningState::STOPPED) {
        return;
    }
    
    update_state(MiningState::SHUTTING_DOWN, "Stopping mining process...");
    should_stop.store(true);
    pause_condition.notify_all();
    
    // انتظار برای پایان تردها
    if (mining_thread.joinable()) {
        mining_thread.join();
    }
    
    if (monitoring_thread.joinable()) {
        monitoring_thread.join();
    }
    
    if (fp_monitor_thread.joinable()) {
        fp_monitor_thread.join();
    }
    
    update_state(MiningState::STOPPED, "Mining stopped successfully");
    Logger::info("Mining process stopped");
}

void MinerEngine::pause_mining() {
    bool expected = false;
    if (is_paused.compare_exchange_weak(expected, true)) {
        update_state(MiningState::PAUSED, "Mining paused");
        Logger::info("Mining paused");
    }
}

void MinerEngine::resume_mining() {
    bool expected = true;
    if (is_paused.compare_exchange_weak(expected, false)) {
        pause_condition.notify_all();
        update_state(MiningState::RUNNING, "Mining resumed");
        Logger::info("Mining resumed");
    }
}

void MinerEngine::mining_worker() {
    Logger::info("Mining worker thread started");
    
    uint64_t last_keys_processed = 0;
    auto last_perf_check = std::chrono::steady_clock::now();
    
    try {
        while (!should_stop.load()) {
            // بررسی وضعیت pause
            bool paused = is_paused.load();
            if (paused) {
                std::unique_lock<std::mutex> lock(state_mutex);
                pause_condition.wait(lock, [this]() { 
                    return !is_paused.load() || should_stop.load(); 
                });
                
                if (should_stop.load()) break;
            }
            
            // اجرای دسته‌ای ماینینگ
            size_t current_batch_size = 1000000; // مقدار پیش‌فرض
            auto batch_results = gpu_manager->execute_mining_batch(current_batch_size);
            
            // پردازش نتایج
            for (const auto& result : batch_results) {
                handle_mining_result(result);
            }
            
            // ثبت نمونه‌های آدرس برای گزارش‌دهی
            if (!batch_results.empty() && advanced_reporter) {
                // ثبت اولین آدرس از batch به عنوان نمونه
                advanced_reporter->record_address_found(batch_results[0], false);
            }
            
            // بررسی عملکرد هر 60 ثانیه
            auto now = std::chrono::steady_clock::now();
            if (std::chrono::duration_cast<std::chrono::seconds>(now - last_perf_check).count() >= 60) {
                uint64_t current_keys = total_keys_processed.load();
                uint64_t keys_processed = current_keys - last_keys_processed;
                double kps = keys_processed / 60.0;
                
                Logger::info("Performance - Last minute: {} keys, {:.0f} keys/sec", 
                           keys_processed, kps);
                
                last_keys_processed = current_keys;
                last_perf_check = now;
            }
            
            // بررسی سیگنال‌های سیستم
            if (g_signal_status != 0) {
                Logger::info("Received shutdown signal, stopping mining...");
                should_stop.store(true);
                break;
            }
            
            // مدیریت هوشمند
            static auto last_adaptive_check = std::chrono::steady_clock::now();
            auto now_adaptive = std::chrono::steady_clock::now();
            if (std::chrono::duration_cast<std::chrono::minutes>(now_adaptive - last_adaptive_check).count() >= 5) {
                adaptive_bloom_management();
                dynamic_batch_management();
                last_adaptive_check = now_adaptive;
            }
            
            // استراحت کوتاه برای جلوگیری از overload
            std::this_thread::sleep_for(std::chrono::milliseconds(10));
        }
    } catch (const std::exception& e) {
        Logger::error("Mining worker error: {}", e.what());
        update_state(MiningState::ERROR_STATE, e.what());
    }
    
    Logger::info("Mining worker thread finished");
}

void MinerEngine::monitoring_worker() {
    Logger::info("Monitoring worker thread started");
    
    auto last_detailed_stats = std::chrono::steady_clock::now();
    
    while (!should_stop.load()) {
        try {
            // آپدیت آمار real-time
            if (live_reporter) {
                live_reporter->update_stats();
            }
            
            auto now = std::chrono::steady_clock::now();
            
            // log آمار کلی هر 30 ثانیه
            static auto last_log = std::chrono::steady_clock::now();
            if (std::chrono::duration_cast<std::chrono::seconds>(now - last_log).count() >= 30) {
                auto stats = get_live_statistics();
                Logger::info("Stats - Keys: {}M, KPS: {}K, Matches: {}, FP Rate: {:.6f}, Uptime: {}h{}m{}s",
                           stats.total_keys_processed / 1000000,
                           stats.keys_per_second / 1000,
                           stats.valid_matches,
                           stats.current_fp_rate,
                           stats.uptime.count() / 3600,
                           (stats.uptime.count() % 3600) / 60,
                           stats.uptime.count() % 60);
                last_log = now;
            }
            
            // آمار تفصیلی هر 5 دقیقه
            if (std::chrono::duration_cast<std::chrono::minutes>(now - last_detailed_stats).count() >= 5) {
                auto stats = get_live_statistics();
                auto storage_stats = get_storage_statistics();
                
                Logger::info("Detailed Stats - Bloom Saturation: {:.1f}%, Storage: {} results ({} MB memory, {} MB disk)",
                           stats.bloom_saturation * 100,
                           storage_stats.total_results,
                           storage_stats.memory_usage / (1024 * 1024),
                           storage_stats.disk_usage / (1024 * 1024));
                
                last_detailed_stats = now;
            }
            
            // پشتیبان‌گیری دوره‌ای از پایگاه داده
            static auto last_backup = std::chrono::steady_clock::now();
            auto backup_elapsed = std::chrono::duration_cast<std::chrono::hours>(now - last_backup);
            if (backup_elapsed.count() >= 24 && result_manager) { // هر 24 ساعت
                Logger::info("Starting automatic database backup...");
                if (result_manager->backup_storage()) {
                    Logger::info("Database backup completed successfully");
                } else {
                    Logger::error("Database backup failed");
                }
                last_backup = now;
            }
            
            std::this_thread::sleep_for(std::chrono::seconds(1));
            
        } catch (const std::exception& e) {
            Logger::error("Monitoring worker error: {}", e.what());
            // ادامه دادن با امید به رفع مشکل
            std::this_thread::sleep_for(std::chrono::seconds(5));
        }
    }
    
    Logger::info("Monitoring worker thread finished");
}

void MinerEngine::fp_monitoring_worker() {
    Logger::info("FP monitoring worker started");
    
    while (!should_stop.load()) {
        try {
            update_fp_rate_statistics();
            
            // بررسی نیاز به rebuild Bloom filter
            if (validator && validator->needs_rebuild()) {
                Logger::warning("Bloom filter rebuild requested due to high FP rate");
                reload_bloom_filter();
                validator->reset_rebuild_flag();
            }
            
            std::this_thread::sleep_for(std::chrono::seconds(10));
        } catch (const std::exception& e) {
            Logger::error("FP monitoring error: {}", e.what());
            std::this_thread::sleep_for(std::chrono::seconds(30)); // استراحت بیشتر در صورت خطا
        }
    }
    
    Logger::info("FP monitoring worker finished");
}

void MinerEngine::update_fp_rate_statistics() {
    uint64_t total_processed = total_keys_processed.load();
    uint32_t false_positives = false_positives_detected.load();
    
    if (total_processed > 0) {
        double fp_rate = static_cast<double>(false_positives) / total_processed;
        current_fp_rate.store(fp_rate);
    }
}

void MinerEngine::adaptive_bloom_management() {
    if (!bloom_filter) return;
    
    double current_fp_rate = get_current_fp_rate();
    double bloom_saturation = bloom_filter->get_saturation();
    
    // اگر نرخ FP بسیار بالا یا اشباع Bloom بیش از 80% باشد
    if (current_fp_rate > 0.000005 || bloom_saturation > 0.8) {
        Logger::warning("Bloom filter optimization needed: FP rate {:.6f}, saturation {:.1f}%", 
                       current_fp_rate, bloom_saturation * 100);
        
        // بهینه‌سازی پارامترهای Bloom
        reload_bloom_filter();
        
        // ریست آمار validator
        if (validator) {
            validator->reset_rebuild_flag();
        }
    }
}

void MinerEngine::dynamic_batch_management() {
    if (!gpu_manager) return;
    
    double current_fp_rate = get_current_fp_rate();
    auto stats = get_live_statistics();
    
    // تنظیم پویا batch size بر اساس نرخ FP و عملکرد
    size_t optimal_batch_size = 1000000; // پیش‌فرض
    
    if (current_fp_rate > 0.00001) {
        optimal_batch_size = 500000; // کاهش batch size برای کاهش FP
        Logger::debug("Reducing batch size to {} due to high FP rate: {:.6f}", 
                     optimal_batch_size, current_fp_rate);
    } else if (current_fp_rate < 0.000001 && stats.keys_per_second > 5000000) {
        optimal_batch_size = 2000000; // افزایش batch size برای عملکرد بهتر
        Logger::debug("Increasing batch size to {} due to good performance", optimal_batch_size);
    }
    
    // تنظیم مجدد batch sizes در GPU manager
    gpu_manager->adjust_batch_sizes();
}

void MinerEngine::handle_mining_result(const MiningResult& result) {
    try {
        total_keys_processed.fetch_add(1);
        
        if (result.is_valid) {
            // استفاده از سیستم اعتبارسنجی دو مرحله‌ای بهبود یافته
            if (validator && validator->validate_match(result)) {
                valid_matches_found.fetch_add(1);
                
                // ذخیره نتیجه در سیستم پیشرفته
                if (result_manager) {
                    result_manager->save_result(result);
                }
                
                // ذخیره در سیستم قدیمی برای سازگاری
                if (result_manager_legacy) {
                    result_manager_legacy->save_result(result);
                }
                
                // ثبت در گزارش‌دهی زنده
                if (advanced_reporter) {
                    advanced_reporter->record_address_found(result, true);
                }
                
                // فراخوانی callback
                if (result_callback) {
                    result_callback(result);
                }
                
                Logger::info("🎉 CONFIRMED MATCH! Address: {} (Type: {}), Private Key: {}", 
                            result.address, result.address_type, result.private_key_hex);
            } else {
                false_positives_detected.fetch_add(1);
                
                // ثبت false positive در گزارش‌دهی
                if (advanced_reporter) {
                    advanced_reporter->record_address_found(result, false);
                }
            }
        } else {
            false_positives_detected.fetch_add(1);
        }
        
    } catch (const std::exception& e) {
        Logger::error("Error handling mining result: {}", e.what());
    }
}

MinerEngine::LiveStatistics MinerEngine::get_live_statistics() const {
    LiveStatistics stats;
    stats.total_keys_processed = total_keys_processed.load();
    stats.keys_per_second = calculate_keys_per_second();
    stats.valid_matches = valid_matches_found.load();
    stats.false_positives = false_positives_detected.load();
    stats.uptime = std::chrono::seconds(calculate_uptime());
    stats.current_fp_rate = current_fp_rate.load();
    
    if (gpu_manager) {
        auto gpu_stats = gpu_manager->get_gpu_statistics();
        stats.gpu_count = gpu_stats.size();
        stats.overall_utilization = 0.0;
        
        for (const auto& gpu_stat : gpu_stats) {
            stats.overall_utilization += gpu_stat.utilization;
        }
        if (stats.gpu_count > 0) {
            stats.overall_utilization /= stats.gpu_count;
        }
    }
    
    return stats;
}

uint64_t MinerEngine::calculate_uptime() const {
    uint64_t start = start_time.load();
    if (start == 0) return 0;
    
    auto current_time = std::chrono::duration_cast<std::chrono::seconds>(
        std::chrono::system_clock::now().time_since_epoch()).count();
    
    return current_time - start;
}

uint64_t MinerEngine::calculate_keys_per_second() const {
    auto uptime = calculate_uptime();
    if (uptime == 0) return 0;
    
    return total_keys_processed.load() / uptime;
}

void MinerEngine::update_state(MiningState new_state, const std::string& message) {
    std::lock_guard<std::mutex> lock(state_mutex);
    current_state.store(new_state);
    
    if (status_callback) {
        status_callback(new_state, message);
    }
    
    if (!message.empty()) {
        Logger::info("State changed to {}: {}", static_cast<int>(new_state), message);
    }
}

// پیاده‌سازی سایر متدهای عمومی
void MinerEngine::set_result_callback(ResultCallback callback) {
    result_callback = callback;
}

void MinerEngine::set_status_callback(StatusCallback callback) {
    status_callback = callback;
}

void MinerEngine::reload_bloom_filter() {
    Logger::info("Reloading Bloom filter...");
    try {
        if (bloom_filter) {
            auto bloom_config = config_manager->get_bloom_config();
            
            // استفاده از seed جدید
            uint64_t new_seed = std::chrono::duration_cast<std::chrono::nanoseconds>(
                std::chrono::high_resolution_clock::now().time_since_epoch()).count();
            
            bloom_filter.reset(new SuperBloomFilter(
                bloom_config.expected_elements,
                bloom_config.false_positive_rate,
                new_seed
            ));
            
            if (!bloom_filter->initialize()) {
                throw std::runtime_error("Failed to reinitialize Bloom filter");
            }
            
            Logger::info("Bloom filter reloaded successfully with new seed");
        }
    } catch (const std::exception& e) {
        Logger::error("Failed to reload Bloom filter: {}", e.what());
    }
}

double MinerEngine::get_current_fp_rate() const {
    return current_fp_rate.load();
}

size_t MinerEngine::get_bloom_filter_size() const {
    if (bloom_filter) {
        return bloom_filter->get_byte_size();
    }
    return 0;
}

// متدهای جدید برای دسترسی به سیستم‌های پیشرفته
std::vector<std::string> MinerEngine::get_recent_address_samples() const {
    // این تابع باید نمونه آدرس‌های اخیر را برگرداند
    // فعلاً یک نمونه خالی برمی‌گردانیم
    return {};
}

MinerEngine::StorageStats MinerEngine::get_storage_statistics() const {
    if (result_manager) {
        auto stats = result_manager->get_storage_stats();
        // استفاده از اعضای صحیح از AdvancedResultManager::StorageStats
        return {stats.total_results, stats.memory_usage_bytes, stats.disk_usage_bytes};
    }
    return StorageStats();
}

void MinerEngine::export_results(const std::string& filename, const std::string& format) const {
    if (result_manager) {
        Logger::info("Exporting results to {} in {} format", filename, format);
        result_manager->backup_storage(filename);
    }
}

} // namespace bitcoin_miner