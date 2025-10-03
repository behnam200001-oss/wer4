#pragma once
#ifndef ADVANCED_HASH_FUNCTIONS_H
#define ADVANCED_HASH_FUNCTIONS_H

#include <vector>
#include <cstdint>
#include <string>
#include <memory>
#include <array>
#include "../utils/cuda_utils.h"
#include "../utils/logger.h"

namespace bitcoin_miner {

// ثابت‌های الگوریتم SHA256
constexpr uint32_t SHA256_K[64] = {
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
};

// ثابت‌های الگوریتم RIPEMD160
constexpr uint32_t RIPEMD160_K[5] = {
    0x00000000, 0x5a827999, 0x6ed9eba1, 0x8f1bbcdc, 0xa953fd4e
};

constexpr uint32_t RIPEMD160_KK[5] = {
    0x50a28be6, 0x5c4dd124, 0x6d703ef3, 0x7a6d76e9, 0x00000000
};

class AdvancedHashFunctions {
public:
    // انواع الگوریتم‌های هش
    enum class Algorithm {
        SHA256,
        SHA256D,
        RIPEMD160,
        HASH160,
        HASH256,
        HMAC_SHA256,
        PBKDF2_SHA256
    };

    // ساختار برای نگهداری نتیجه هش
    struct HashResult {
        std::vector<uint8_t> data;
        Algorithm algorithm;
        double computation_time_ms;
        size_t input_size;
        bool verified;
        
        HashResult() : algorithm(Algorithm::SHA256), computation_time_ms(0.0), 
                      input_size(0), verified(false) {}
    };

    // ساختار برای پیکربندی
    struct Config {
        bool use_gpu_acceleration;
        size_t gpu_batch_size;
        size_t cpu_thread_count;
        bool enable_avx2;
        bool enable_sha_ni;
        size_t max_buffer_size;
        
        Config() : use_gpu_acceleration(true), gpu_batch_size(1000000),
                  cpu_thread_count(8), enable_avx2(true), enable_sha_ni(false),
                  max_buffer_size(1024 * 1024 * 1024) {} // 1GB
    };

    // SHA256 پایه
    static HashResult sha256(const std::vector<uint8_t>& data);
    static HashResult sha256(const uint8_t* data, size_t length);
    static std::vector<HashResult> sha256_batch(const std::vector<std::vector<uint8_t>>& data_batch);
    
    // SHA256d (double SHA256)
    static HashResult sha256d(const std::vector<uint8_t>& data);
    static HashResult sha256d(const uint8_t* data, size_t length);
    static std::vector<HashResult> sha256d_batch(const std::vector<std::vector<uint8_t>>& data_batch);
    
    // RIPEMD160
    static HashResult ripemd160(const std::vector<uint8_t>& data);
    static HashResult ripemd160(const uint8_t* data, size_t length);
    static std::vector<HashResult> ripemd160_batch(const std::vector<std::vector<uint8_t>>& data_batch);
    
    // Hash160 (RIPEMD160(SHA256))
    static HashResult hash160(const std::vector<uint8_t>& data);
    static HashResult hash160(const uint8_t* data, size_t length);
    static std::vector<HashResult> hash160_batch(const std::vector<std::vector<uint8_t>>& data_batch);
    
    // HMAC-SHA256
    static HashResult hmac_sha256(const std::vector<uint8_t>& key, 
                                 const std::vector<uint8_t>& data);
    
    // PBKDF2 with HMAC-SHA256
    static HashResult pbkdf2_hmac_sha256(const std::vector<uint8_t>& password,
                                        const std::vector<uint8_t>& salt,
                                        int iterations = 2048,
                                        size_t key_length = 32);

    // تبدیل هش به رشته هگزادسیمال
    static std::string to_hex(const std::vector<uint8_t>& data);
    static std::vector<uint8_t> from_hex(const std::string& hex);
    static std::string to_hex_upper(const std::vector<uint8_t>& data);

    // مقایسه دو هش
    static bool compare(const std::vector<uint8_t>& hash1, 
                       const std::vector<uint8_t>& hash2);
    static bool compare(const HashResult& result1, const HashResult& result2);

    // محاسبه هش از رشته
    static HashResult sha256(const std::string& data);
    static HashResult hash160(const std::string& data);

    // اعتبارسنجی هش
    static bool verify_hash(const HashResult& result, const std::vector<uint8_t>& expected);
    static bool verify_checksum(const std::vector<uint8_t>& data, const std::vector<uint8_t>& checksum);

    // ابزارهای کمکی
    static std::vector<uint8_t> concat(const std::vector<uint8_t>& a, const std::vector<uint8_t>& b);
    static std::vector<uint8_t> xor_vectors(const std::vector<uint8_t>& a, const std::vector<uint8_t>& b);
    static std::vector<uint8_t> pad_data(const std::vector<uint8_t>& data, size_t block_size = 64);

    // پیکربندی
    static void set_config(const Config& config);
    static Config get_config();

private:
    static Config current_config;
    
    // پیاده‌سازی داخلی SHA256
    class SHA256Impl;
    
    // پیاده‌سازی داخلی RIPEMD160  
    class RIPEMD160Impl;
    
    // پیاده‌سازی داخلی GPU
    class GPUHashImpl;
};

// کلاس برای محاسبات هش روی GPU
class GPUHashAccelerator {
public:
    GPUHashAccelerator();
    ~GPUHashAccelerator();

    // مقداردهی اولیه
    bool initialize(const AdvancedHashFunctions::Config& config = AdvancedHashFunctions::Config());
    
    // محاسبه دسته‌ای SHA256 روی GPU
    std::vector<AdvancedHashFunctions::HashResult> sha256_batch(
        const std::vector<std::vector<uint8_t>>& data_batch);
    
    // محاسبه دسته‌ای Hash160 روی GPU
    std::vector<AdvancedHashFunctions::HashResult> hash160_batch(
        const std::vector<std::vector<uint8_t>>& data_batch);
    
    // محاسبه دسته‌ای SHA256d روی GPU (برای mining)
    std::vector<AdvancedHashFunctions::HashResult> sha256d_batch(
        const std::vector<std::vector<uint8_t>>& data_batch);

    // آمار عملکرد
    struct PerformanceStats {
        size_t total_hashes;
        double total_time_ms;
        double hashes_per_second;
        double gpu_utilization;
        size_t memory_used;
        size_t peak_memory;
        double average_batch_time;
        
        PerformanceStats() : total_hashes(0), total_time_ms(0.0), hashes_per_second(0.0),
                           gpu_utilization(0.0), memory_used(0), peak_memory(0),
                           average_batch_time(0.0) {}
    };
    
    PerformanceStats get_performance_stats() const;
    void reset_stats();
    
    // مدیریت حافظه
    size_t get_available_memory() const;
    bool optimize_for_batch_size(size_t estimated_batch_size);

    // وضعیت سیستم
    bool is_initialized() const;
    std::string get_gpu_info() const;

private:
    class Impl;
    std::unique_ptr<Impl> impl_;
};

// توابع کمکی پیشرفته برای فرمت‌های مختلف
namespace AdvancedHashUtils {
    
    // محاسبه checksum (4 بایت اول SHA256d)
    static std::vector<uint8_t> checksum(const std::vector<uint8_t>& data);
    
    // بررسی checksum
    static bool verify_checksum(const std::vector<uint8_t>& data);
    
    // محاسبه Merkle Root
    static std::vector<uint8_t> compute_merkle_root(
        const std::vector<std::vector<uint8_t>>& transactions);
    
    // محاسبه Merkle Root بهینه شده
    static std::vector<uint8_t> compute_merkle_root_optimized(
        const std::vector<std::vector<uint8_t>>& transactions);
    
    // ساختار برای تحلیل کارایی
    struct BenchmarkResult {
        size_t data_size;
        size_t batch_size;
        double cpu_time_ms;
        double gpu_time_ms;
        double speedup;
        double accuracy;
        size_t memory_usage;
        double power_consumption;
        
        BenchmarkResult() : data_size(0), batch_size(0), cpu_time_ms(0.0), gpu_time_ms(0.0),
                          speedup(0.0), accuracy(1.0), memory_usage(0), power_consumption(0.0) {}
    };
    
    BenchmarkResult benchmark(const std::vector<std::vector<uint8_t>>& test_data,
                            AdvancedHashFunctions::Algorithm algorithm = AdvancedHashFunctions::Algorithm::SHA256);
    
    // تولید داده تست
    static std::vector<std::vector<uint8_t>> generate_test_data(size_t count, size_t size);
    
    // تحلیل آماری
    struct StatisticalAnalysis {
        double mean_time;
        double std_deviation;
        double min_time;
        double max_time;
        double confidence_interval;
        
        StatisticalAnalysis() : mean_time(0.0), std_deviation(0.0), min_time(0.0),
                              max_time(0.0), confidence_interval(0.0) {}
    };
    
    StatisticalAnalysis analyze_performance(const std::vector<BenchmarkResult>& results);
}

} // namespace bitcoin_miner

#endif // ADVANCED_HASH_FUNCTIONS_H