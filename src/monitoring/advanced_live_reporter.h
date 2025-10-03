#pragma once
#ifndef ADVANCED_LIVE_REPORTER_H
#define ADVANCED_LIVE_REPORTER_H

#include "../core/mining_result.h"
#include "../bloom/super_bloom_filter.h"
#include <functional>
#include <memory>
#include <thread>
#include <atomic>
#include <mutex>
#include <vector>
#include <string>
#include <deque>
#include <map>

namespace bitcoin_miner {

class AdvancedLiveReporter {
public:
    struct LiveStats {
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
        std::map<int, double> gpu_utilizations;
    };
    
    struct AddressSample {
        std::string address;
        std::string private_key_hex;
        std::chrono::system_clock::time_point timestamp;
        bool from_bloom_filter;
    };
    
    using StatsCallback = std::function<LiveStats()>;
    using BloomSampleCallback = std::function<std::vector<std::string>(size_t count)>;

    AdvancedLiveReporter(StatsCallback stats_callback, BloomSampleCallback bloom_callback);
    ~AdvancedLiveReporter();

    void start_reporting();
    void stop_reporting();
    void set_report_interval(std::chrono::seconds interval);
    
    void record_address_found(const MiningResult& result, bool from_bloom_filter = true);
    void record_bloom_sample(const std::string& address);
    
    void enable_detailed_logging(bool enabled);
    void set_max_sample_addresses(size_t max_samples);
    
    std::vector<AddressSample> get_recent_samples() const;
    LiveStats get_current_stats() const;

private:
    class Impl;
    std::unique_ptr<Impl> impl_;
};

} // namespace bitcoin_miner

#endif // ADVANCED_LIVE_REPORTER_H