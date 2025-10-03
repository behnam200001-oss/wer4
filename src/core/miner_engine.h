#pragma once
#ifndef MINER_ENGINE_H
#define MINER_ENGINE_H

#include "../bloom/super_bloom_filter.h"
#include "../crypto/secp256k1.h" // این include باید قبل از mining_result.h باشد
#include "mining_result.h"
#include <atomic>
#include <thread>
#include <mutex>
#include <condition_variable>
#include <memory>
#include <functional>
#include <chrono>
#include <vector>
#include <string>

namespace bitcoin_miner {

// تعاریف forward declaration برای وابستگی‌ها
class ConfigManager;
class MultiGPUManager;
class LiveReporter;
class ResultManager;
class AddressFactory;
class AdvancedLiveReporter;
class AdvancedResultManager;

enum class MiningState {
    STOPPED,
    INITIALIZING,
    RUNNING,
    PAUSED,
    SHUTTING_DOWN,
    ERROR_STATE
};

class MinerEngine {
public:
    struct LiveStatistics {
        uint64_t total_keys_processed{0};
        uint64_t keys_per_second{0};
        uint32_t valid_matches{0};
        uint32_t false_positives{0};
        uint32_t gpu_count{0};
        double overall_utilization{0.0};
        std::chrono::seconds uptime{0};
        double current_fp_rate{0.0};
        double bloom_saturation{0.0};
        size_t bloom_size_mb{0};
        std::vector<std::string> recent_addresses;
        std::vector<std::string> bloom_sample_addresses;
        std::vector<double> gpu_utilizations;
    };

    using ResultCallback = std::function<void(const MiningResult&)>;
    using StatusCallback = std::function<void(MiningState, const std::string&)>;

    MinerEngine();
    ~MinerEngine();

    bool initialize(const std::string& config_file = "");
    void start_mining();
    void stop_mining();
    void pause_mining();
    void resume_mining();
    
    void set_result_callback(ResultCallback callback);
    void set_status_callback(StatusCallback callback);
    
    LiveStatistics get_live_statistics() const;
    double get_current_fp_rate() const;
    size_t get_bloom_filter_size() const;
    void reload_bloom_filter();

    // متدهای جدید برای سیستم پیشرفته
    std::vector<std::string> get_recent_address_samples() const;
    struct StorageStats {
        size_t total_results{0};
        size_t memory_usage{0};
        size_t disk_usage{0};
    };
    StorageStats get_storage_statistics() const;
    void export_results(const std::string& filename, const std::string& format = "json") const;

    // متدهای دسترسی برای internal use
    MultiGPUManager* get_gpu_manager() const { return gpu_manager.get(); }
    SuperBloomFilter* get_bloom_filter() const { return bloom_filter.get(); }
    double get_bloom_saturation() const {
        if (bloom_filter) {
            return bloom_filter->get_saturation();
        }
        return 0.0;
    }

private:
    // اعضای داخلی
    std::atomic<MiningState> current_state{MiningState::STOPPED};
    std::atomic<bool> should_stop{false};
    std::atomic<bool> is_paused{false};
    std::atomic<uint64_t> total_keys_processed{0};
    std::atomic<uint32_t> valid_matches_found{0};
    std::atomic<uint32_t> false_positives_detected{0};
    std::atomic<double> current_fp_rate{0.0};
    std::atomic<uint64_t> start_time{0};
    
    std::thread mining_thread;
    std::thread monitoring_thread;
    std::thread fp_monitor_thread;
    
    // سیستم‌های اصلی
    std::unique_ptr<ConfigManager> config_manager;
    std::unique_ptr<SuperBloomFilter> bloom_filter;
    std::unique_ptr<MultiGPUManager> gpu_manager;
    std::unique_ptr<LiveReporter> live_reporter;
    std::unique_ptr<ResultManager> result_manager_legacy;
    std::unique_ptr<AddressFactory> address_factory;
    
    // سیستم‌های پیشرفته
    std::unique_ptr<AdvancedLiveReporter> advanced_reporter;
    std::unique_ptr<AdvancedResultManager> result_manager;
    
    // سیستم اعتبارسنجی
    class TwoStageValidator;
    std::unique_ptr<TwoStageValidator> validator;
    
    ResultCallback result_callback;
    StatusCallback status_callback;
    
    mutable std::mutex state_mutex;
    std::condition_variable pause_condition;

    // متدهای داخلی
    bool load_configuration();
    void validate_environment() const;
    void setup_bloom_filter();
    void initialize_gpu_system();
    void initialize_subsystems();
    void cleanup_resources();
    
    void mining_worker();
    void monitoring_worker();
    void fp_monitoring_worker();
    
    void handle_mining_result(const MiningResult& result);
    void update_state(MiningState new_state, const std::string& message = "");
    void update_fp_rate_statistics();
    
    void adaptive_bloom_management();
    void dynamic_batch_management();
    
    uint64_t calculate_uptime() const;
    uint64_t calculate_keys_per_second() const;
};

} // namespace bitcoin_miner

#endif // MINER_ENGINE_H