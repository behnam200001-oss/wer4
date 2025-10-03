#include "live_reporter.h"
#include "utils/logger.h"
#include "utils/format_utils.h"
#include <iostream>
#include <iomanip>
#include <sstream>
#include <chrono>
#include <fstream>
#include <deque>
#include <mutex>
#include <thread>
#include <atomic>

namespace bitcoin_miner {

class LiveReporter::Impl {
public:
    Impl(DataCallback callback) 
        : data_callback_(callback),
          reporting_interval_(std::chrono::seconds(30)),
          console_output_(true),
          file_output_(false),
          web_dashboard_(false),
          running_(false) {}

    ~Impl() {
        stop_reporting();
    }

    void start_reporting() {
        if (running_.load()) return;
        
        running_.store(true);
        reporter_thread_ = std::thread(&Impl::reporting_loop, this);
        Logger::info("Live reporting started");
    }

    void stop_reporting() {
        if (!running_.load()) return;
        
        running_.store(false);
        if (reporter_thread_.joinable()) {
            reporter_thread_.join();
        }
        Logger::info("Live reporting stopped");
    }

    void set_report_interval(std::chrono::seconds interval) {
        reporting_interval_ = interval;
    }

    void enable_console_output(bool enabled) {
        console_output_ = enabled;
    }

    void enable_file_output(bool enabled, const std::string& filename) {
        file_output_ = enabled;
        if (enabled && !filename.empty()) {
            log_file_.open(filename, std::ios::app);
            if (!log_file_.is_open()) {
                Logger::error("Failed to open log file: {}", filename);
                file_output_ = false;
            }
        }
    }

    void enable_web_dashboard(bool enabled, int port) {
        web_dashboard_ = enabled;
        web_port_ = port;
    }

    void update_stats() {
        if (!running_.load()) return;
        
        auto data = data_callback_();
        {
            std::lock_guard<std::mutex> lock(data_mutex_);
            last_data_ = data;
        }
        
        if (console_output_) {
            print_advanced_console_report(data);
        }
        
        if (file_output_ && log_file_.is_open()) {
            print_file_report(data);
        }
    }

    void record_event(const std::string& event_type, const std::string& details) {
        std::lock_guard<std::mutex> lock(events_mutex_);
        Event new_event;
        new_event.type = event_type;
        new_event.details = details;
        new_event.timestamp = std::chrono::system_clock::now();
        
        events_.push_back(new_event);
        
        if (events_.size() > 1000) {
            events_.pop_front();
        }
        
        Logger::info("Event recorded: {} - {}", event_type, details);
    }

    void set_alert_callback(AlertCallback callback) {
        alert_callback_ = callback;
    }

private:
    DataCallback data_callback_;
    AlertCallback alert_callback_;
    std::chrono::seconds reporting_interval_;
    std::thread reporter_thread_;
    std::atomic<bool> running_;
    
    bool console_output_;
    bool file_output_;
    std::ofstream log_file_;
    
    bool web_dashboard_;
    int web_port_;
    
    LiveData last_data_;
    std::mutex data_mutex_;
    
    struct Event {
        std::string type;
        std::string details;
        std::chrono::system_clock::time_point timestamp;
    };
    
    std::deque<Event> events_;
    std::mutex events_mutex_;
    
    void reporting_loop() {
        auto last_report = std::chrono::steady_clock::now();
        
        while (running_.load()) {
            auto now = std::chrono::steady_clock::now();
            auto elapsed = std::chrono::duration_cast<std::chrono::seconds>(now - last_report);
            
            if (elapsed >= reporting_interval_) {
                update_stats();
                last_report = now;
            }
            
            std::this_thread::sleep_for(std::chrono::seconds(1));
        }
    }
    
    void print_advanced_console_report(const LiveData& data) {
        std::cout << "\n\n";
        std::cout << "╔════════════════════════════════════════════════════════════════╗\n";
        std::cout << "║               🚀 ADVANCED MINING DASHBOARD 🚀                ║\n";
        std::cout << "╠════════════════════════════════════════════════════════════════╣\n";
        std::cout << "║ Time: " << std::left << std::setw(52) 
                  << FormatUtils::get_current_timestamp() << " ║\n";
        std::cout << "║ Total Keys: " << std::setw(45) 
                  << FormatUtils::format_large_number(data.total_keys_processed) << " ║\n";
        std::cout << "║ Speed: " << std::setw(48)
                  << FormatUtils::format_hashrate(data.keys_per_second) << " ║\n";
        std::cout << "║ Valid Matches: " << std::setw(42) 
                  << data.valid_matches << " ║\n";
        std::cout << "║ False Positives: " << std::setw(40) 
                  << data.false_positives << " ║\n";
        std::cout << "║ FP Rate: " << std::setw(45)
                  << std::scientific << std::setprecision(2) << data.current_fp_rate << " ║\n";
        std::cout << "║ GPU Utilization: " << std::setw(38) 
                  << FormatUtils::format_percentage(data.overall_utilization) << " ║\n";
        std::cout << "║ Uptime: " << std::setw(47)
                  << FormatUtils::format_duration(data.uptime.count()) << " ║\n";
        
        if (!data.current_status.empty()) {
            std::cout << "║ Status: " << std::setw(47) << data.current_status << " ║\n";
        }
        
        std::cout << "╚════════════════════════════════════════════════════════════════╝\n";
        
        if (data.current_fp_rate > 0.00001) {
            std::cout << "⚠️  WARNING: High FP rate detected - consider optimizing Bloom filter\n";
        }
        
        if (data.overall_utilization < 50.0) {
            std::cout << "⚠️  WARNING: Low GPU utilization - check workload distribution\n";
        }
        
        if (data.keys_per_second < 1000000) {
            std::cout << "⚠️  WARNING: Low mining speed - check system configuration\n";
        }
        
        if (!data.recent_finds.empty()) {
            std::cout << "\n🎉 RECENT FINDS:\n";
            for (size_t i = 0; i < std::min(data.recent_finds.size(), size_t(3)); i++) {
                std::cout << "   " << (i + 1) << ". " << data.recent_finds[i] << "\n";
            }
        }
        
        std::cout << "\n📊 SYSTEM STATUS:\n";
        std::cout << "   GPUs Active: " << data.gpu_count << "\n";
        std::string health_status = (data.overall_utilization > 70.0 ? "✅ Excellent" : 
                                   data.overall_utilization > 40.0 ? "⚠️ Good" : "❌ Poor");
        std::cout << "   Overall Health: " << health_status << "\n";
        
        std::cout << std::endl;
    }
    
    void print_file_report(const LiveData& data) {
        std::stringstream ss;
        ss << "REPORT " << FormatUtils::get_current_timestamp() << " | "
           << "Keys: " << data.total_keys_processed << " | "
           << "Speed: " << data.keys_per_second << " keys/s | "
           << "Matches: " << data.valid_matches << " | "
           << "False: " << data.false_positives << " | "
           << "FP Rate: " << std::scientific << data.current_fp_rate << " | "
           << "GPU: " << FormatUtils::format_percentage(data.overall_utilization) << " | "
           << "Uptime: " << data.uptime.count() << "s";
        
        if (!data.current_status.empty()) {
            ss << " | Status: " << data.current_status;
        }
        
        if (log_file_.is_open()) {
            log_file_ << ss.str() << std::endl;
            log_file_.flush();
        }
    }
    
    void trigger_alert(const std::string& alert, const std::string& severity) {
        if (alert_callback_) {
            alert_callback_(alert, severity);
        }
    }
};

// پیاده‌سازی متدهای اصلی LiveReporter
LiveReporter::LiveReporter(DataCallback callback) 
    : impl_(std::make_unique<Impl>(callback)) {}

LiveReporter::~LiveReporter() = default;

void LiveReporter::start_reporting() { 
    impl_->start_reporting(); 
}

void LiveReporter::stop_reporting() { 
    impl_->stop_reporting(); 
}

void LiveReporter::set_report_interval(std::chrono::seconds interval) {
    impl_->set_report_interval(interval);
}

void LiveReporter::enable_console_output(bool enabled) {
    impl_->enable_console_output(enabled);
}

void LiveReporter::enable_file_output(bool enabled, const std::string& filename) {
    impl_->enable_file_output(enabled, filename);
}

void LiveReporter::enable_web_dashboard(bool enabled, int port) {
    impl_->enable_web_dashboard(enabled, port);
}

void LiveReporter::record_event(const std::string& event_type, const std::string& details) {
    impl_->record_event(event_type, details);
}

void LiveReporter::update_stats() {
    impl_->update_stats();
}

void LiveReporter::set_alert_callback(AlertCallback callback) {
    impl_->set_alert_callback(callback);
}

} // namespace bitcoin_miner