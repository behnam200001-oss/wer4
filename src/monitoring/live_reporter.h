#pragma once
#ifndef LIVE_REPORTER_H
#define LIVE_REPORTER_H

#include <functional>
#include <memory>
#include <thread>
#include <atomic>
#include <mutex>
#include <vector>
#include <string>
#include <chrono>

namespace bitcoin_miner {

class LiveReporter {
public:
    struct LiveData {
        uint64_t total_keys_processed{0};
        uint64_t keys_per_second{0};
        uint32_t valid_matches{0};
        uint32_t false_positives{0};
        uint32_t gpu_count{0};
        double overall_utilization{0.0};
        std::chrono::seconds uptime{0};
        double current_fp_rate{0.0};
        std::vector<std::string> recent_finds;
        std::string current_status;
    };
    
    using DataCallback = std::function<LiveData()>;
    
    LiveReporter(DataCallback callback);
    ~LiveReporter();
    
    void start_reporting();
    void stop_reporting();
    void set_report_interval(std::chrono::seconds interval);
    void enable_console_output(bool enabled);
    void enable_file_output(bool enabled, const std::string& filename = "");
    void enable_web_dashboard(bool enabled, int port = 8080);
    void record_event(const std::string& event_type, const std::string& details);
    void update_stats();
    
    using AlertCallback = std::function<void(const std::string& alert, const std::string& severity)>;
    void set_alert_callback(AlertCallback callback);
    
private:
    class Impl;
    std::unique_ptr<Impl> impl_;
    
    LiveReporter(const LiveReporter&) = delete;
    LiveReporter& operator=(const LiveReporter&) = delete;
};

} // namespace bitcoin_miner

#endif // LIVE_REPORTER_H