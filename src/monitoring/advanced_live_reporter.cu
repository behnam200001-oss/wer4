#include "advanced_live_reporter.h"
#include "../utils/logger.h"
#include "../utils/format_utils.h"
#include <iostream>
#include <iomanip>
#include <sstream>
#include <chrono>
#include <algorithm>
#include <fstream>

namespace bitcoin_miner {

class AdvancedLiveReporter::Impl {
public:
    Impl(StatsCallback stats_callback, BloomSampleCallback bloom_callback)
        : stats_callback(stats_callback)
        , bloom_callback(bloom_callback)
        , report_interval(std::chrono::seconds(30))
        , detailed_logging(true)
        , max_sample_addresses(50)
        , running(false) {}
   
    ~Impl() {
        stop_reporting();
    }
   
    void start_reporting() {
        if (running) return;
       
        running = true;
        reporter_thread = std::thread(&Impl::reporting_loop, this);
        Logger::info("Advanced live reporter started");
    }
   
    void stop_reporting() {
        if (!running) return;
       
        running = false;
        if (reporter_thread.joinable()) {
            reporter_thread.join();
        }
        Logger::info("Advanced live reporter stopped");
    }
   
    void set_report_interval(std::chrono::seconds interval) {
        report_interval = interval;
    }
   
    void record_address_found(const MiningResult& result, bool from_bloom_filter) {
        std::lock_guard<std::mutex> lock(samples_mutex);
       
        AddressSample sample;
        sample.address = result.address;
        sample.private_key_hex = result.private_key_hex;
        sample.timestamp = std::chrono::system_clock::now();
        sample.from_bloom_filter = from_bloom_filter;
       
        recent_samples.push_back(sample);
       
        // حفظ فقط آخرین نمونه‌ها
        if (recent_samples.size() > max_sample_addresses) {
            recent_samples.pop_front();
        }
       
        if (from_bloom_filter) {
            Logger::info("🎯 BLOOM MATCH - Address: {}", result.address);
        } else {
            Logger::debug("Address generated: {}", result.address);
        }
    }
   
    void record_bloom_sample(const std::string& address) {
        std::lock_guard<std::mutex> lock(bloom_mutex);
        bloom_samples.push_back(address);
       
        // حفظ فقط آخرین نمونه‌ها
        if (bloom_samples.size() > 20) {
            bloom_samples.pop_front();
        }
    }
   
    void enable_detailed_logging(bool enabled) {
        detailed_logging = enabled;
    }
   
    void set_max_sample_addresses(size_t max_samples) {
        max_sample_addresses = max_samples;
    }
   
    std::vector<AddressSample> get_recent_samples() const {
        std::lock_guard<std::mutex> lock(samples_mutex);
        return std::vector<AddressSample>(recent_samples.begin(), recent_samples.end());
    }
   
    LiveStats get_current_stats() const {
        return stats_callback();
    }
private:
    StatsCallback stats_callback;
    BloomSampleCallback bloom_callback;
    std::chrono::seconds report_interval;
    std::thread reporter_thread;
    std::atomic<bool> running;
    std::atomic<bool> detailed_logging;
    std::atomic<size_t> max_sample_addresses;
   
    mutable std::mutex samples_mutex;
    std::deque<AddressSample> recent_samples;
   
    mutable std::mutex bloom_mutex;
    std::deque<std::string> bloom_samples;
   
    void reporting_loop() {
        Logger::info("Advanced live reporter loop started");
       
        auto last_report = std::chrono::steady_clock::now();
        auto last_bloom_sample = std::chrono::steady_clock::now();
       
        while (running) {
            auto now = std::chrono::steady_clock::now();
            auto elapsed = std::chrono::duration_cast<std::chrono::seconds>(now - last_report);
           
            if (elapsed >= report_interval) {
                generate_comprehensive_report();
                last_report = now;
            }
           
            // نمونه‌گیری از Bloom filter هر 2 دقیقه
            auto bloom_elapsed = std::chrono::duration_cast<std::chrono::seconds>(now - last_bloom_sample);
            if (bloom_elapsed >= std::chrono::seconds(120)) {
                update_bloom_samples();
                last_bloom_sample = now;
            }
           
            std::this_thread::sleep_for(std::chrono::seconds(1));
        }
       
        Logger::info("Advanced live reporter loop stopped");
    }
   
    void generate_comprehensive_report() {
        auto stats = stats_callback();
       
        std::stringstream report;
        report << "\n\n";
        report << "╔══════════════════════════════════════════════════════════════════════════════════╗\n";
        report << "║ 🚀 ADVANCED MINING LIVE DASHBOARD 🚀 ║\n";
        report << "╠══════════════════════════════════════════════════════════════════════════════════╣\n";
        report << "║ " << FormatUtils::color_cyan("Time: ") << std::left << std::setw(68)
               << FormatUtils::get_current_timestamp() << " ║\n";
        report << "║ " << FormatUtils::color_green("Total Keys: ") << std::setw(61)
               << FormatUtils::format_large_number(stats.total_keys_processed) << " ║\n";
        report << "║ " << FormatUtils::color_yellow("Speed: ") << std::setw(64)
               << FormatUtils::format_hashrate(stats.keys_per_second) << " ║\n";
        report << "║ " << FormatUtils::color_green("Valid Matches: ") << std::setw(58)
               << stats.valid_matches << " ║\n";
        report << "║ " << FormatUtils::color_red("False Positives: ") << std::setw(56)
               << stats.false_positives << " ║\n";
        report << "║ " << FormatUtils::color_blue("FP Rate: ") << std::setw(62)
               << std::scientific << std::setprecision(2) << stats.current_fp_rate << " ║\n";
        report << "║ " << FormatUtils::color_magenta("GPU Utilization: ") << std::setw(55)
               << FormatUtils::format_percentage(stats.overall_utilization) << " ║\n";
        report << "║ " << FormatUtils::color_cyan("Bloom Saturation: ") << std::setw(54)
               << FormatUtils::format_percentage(stats.bloom_saturation * 100) << " ║\n";
        report << "║ " << FormatUtils::color_white("Bloom Size: ") << std::setw(59)
               << std::to_string(stats.bloom_size_mb) + " MB" << " ║\n";
        report << "║ " << FormatUtils::color_cyan("Uptime: ") << std::setw(63)
               << FormatUtils::format_duration(stats.uptime.count()) << " ║\n";
       
        // نمایش وضعیت GPUها
        if (!stats.gpu_utilizations.empty()) {
            report << "║ " << FormatUtils::color_white("GPU Utilization: ") << std::setw(52);
            for (const auto& gpu : stats.gpu_utilizations) {
                report << "GPU" << gpu.first << ":" << FormatUtils::format_percentage(gpu.second) << " ";
            }
            report << " ║\n";
        }
       
        report << "╚══════════════════════════════════════════════════════════════════════════════════╝\n";
       
        // نمایش نمونه آدرس‌های اخیر
        display_recent_addresses(report);
       
        // نمایش نمونه‌های Bloom filter
        display_bloom_samples(report, stats);
       
        // نمایش هشدارها
        display_alerts(report, stats);
       
        std::cout << report.str() << std::endl;
       
        // ذخیره گزارش مفصل در فایل
        save_detailed_report(stats);
    }
   
    void display_recent_addresses(std::stringstream& report) {
        auto samples = get_recent_samples();
        if (!samples.empty()) {
            report << "\n🎯 RECENTLY PROCESSED ADDRESSES (Last " << samples.size() << "):\n";
           
            size_t display_count = std::min(samples.size(), size_t(8));
            for (size_t i = 0; i < display_count; i++) {
                const auto& sample = samples[i];
                auto time_str = FormatUtils::format_timestamp(
                    std::chrono::duration_cast<std::chrono::seconds>(
                        sample.timestamp.time_since_epoch()).count());
               
                std::string status = sample.from_bloom_filter ?
                    FormatUtils::color_green("[BLOOM MATCH]") :
                    FormatUtils::color_yellow("[GENERATED]");
               
                report << " " << (i + 1) << ". " << status << " "
                       << sample.address << " - " << time_str << "\n";
               
                if (sample.from_bloom_filter && detailed_logging) {
                    report << " Private Key: " << sample.private_key_hex << "\n";
                }
            }
           
            if (samples.size() > display_count) {
                report << " ... and " << (samples.size() - display_count) << " more addresses\n";
            }
        }
    }
   
    void display_bloom_samples(std::stringstream& report, const LiveStats& stats) {
        std::lock_guard<std::mutex> lock(bloom_mutex);
       
        if (!bloom_samples.empty()) {
            report << "\n🔍 BLOOM FILTER SAMPLE ADDRESSES:\n";
           
            size_t display_count = std::min(bloom_samples.size(), size_t(5));
            for (size_t i = 0; i < display_count; i++) {
                report << " " << (i + 1) << ". " << bloom_samples[i] << "\n";
            }
           
            report << " Bloom Filter Status: " << stats.bloom_size_mb << " MB, "
                   << FormatUtils::format_percentage(stats.bloom_saturation * 100)
                   << " saturated, FP Rate: " << std::scientific << stats.current_fp_rate << "\n";
        }
    }
   
    void display_alerts(std::stringstream& report, const LiveStats& stats) {
        report << "\n⚠️ SYSTEM ALERTS:\n";
       
        bool has_alerts = false;
       
        if (stats.current_fp_rate > 0.00001) {
            report << " ❌ HIGH FALSE POSITIVE RATE: " << std::scientific << stats.current_fp_rate
                   << " - Consider optimizing Bloom filter\n";
            has_alerts = true;
        }
       
        if (stats.bloom_saturation > 0.8) {
            report << " 🟡 BLOOM FILTER SATURATION: " << FormatUtils::format_percentage(stats.bloom_saturation * 100)
                   << " - Performance may degrade\n";
            has_alerts = true;
        }
       
        if (stats.overall_utilization < 50.0) {
            report << " 🔶 LOW GPU UTILIZATION: " << FormatUtils::format_percentage(stats.overall_utilization)
                   << " - Check workload distribution\n";
            has_alerts = true;
        }
       
        if (stats.keys_per_second < 1000000) {
            report << " 🔶 LOW MINING SPEED: " << FormatUtils::format_hashrate(stats.keys_per_second)
                   << " - Check system configuration\n";
            has_alerts = true;
        }
       
        if (!has_alerts) {
            report << " ✅ All systems operating normally\n";
        }
    }
   
    void update_bloom_samples() {
        if (bloom_callback) {
            auto new_samples = bloom_callback(10); // دریافت 10 نمونه جدید
            std::lock_guard<std::mutex> lock(bloom_mutex);
           
            for (const auto& sample : new_samples) {
                bloom_samples.push_back(sample);
            }
           
            // حفظ اندازه
            while (bloom_samples.size() > 20) {
                bloom_samples.pop_front();
            }
           
            Logger::debug("Updated Bloom filter samples: {} addresses", new_samples.size());
        }
    }
   
    void save_detailed_report(const LiveStats& stats) {
        if (!detailed_logging) return;
       
        try {
            auto now = std::chrono::system_clock::now();
            auto timestamp = std::chrono::duration_cast<std::chrono::seconds>(
                now.time_since_epoch()).count();
           
            std::string filename = "outputs/logs/detailed_report_" + std::to_string(timestamp) + ".log";
            std::ofstream file(filename);
           
            if (file.is_open()) {
                file << "Detailed Mining Report - " << FormatUtils::get_current_timestamp() << "\n";
                file << "==========================================\n\n";
               
                file << "Performance Statistics:\n";
                file << " Total Keys Processed: " << stats.total_keys_processed << "\n";
                file << " Current Speed: " << stats.keys_per_second << " keys/sec\n";
                file << " Valid Matches: " << stats.valid_matches << "\n";
                file << " False Positives: " << stats.false_positives << "\n";
                file << " FP Rate: " << std::scientific << stats.current_fp_rate << "\n";
                file << " GPU Utilization: " << FormatUtils::format_percentage(stats.overall_utilization) << "\n";
                file << " Bloom Saturation: " << FormatUtils::format_percentage(stats.bloom_saturation * 100) << "\n";
                file << " Bloom Size: " << stats.bloom_size_mb << " MB\n";
                file << " Uptime: " << FormatUtils::format_duration(stats.uptime.count()) << "\n\n";
               
                // ذخیره نمونه آدرس‌ها
                auto samples = get_recent_samples();
                if (!samples.empty()) {
                    file << "Recent Address Samples:\n";
                    for (const auto& sample : samples) {
                        file << " " << (sample.from_bloom_filter ? "[MATCH] " : "[GEN] ")
                             << sample.address << " - "
                             << FormatUtils::format_timestamp(std::chrono::duration_cast<std::chrono::seconds>(
                                 sample.timestamp.time_since_epoch()).count()) << "\n";
                    }
                    file << "\n";
                }
               
                file.close();
            }
        } catch (const std::exception& e) {
            Logger::error("Failed to save detailed report: {}", e.what());
        }
    }
};

} // namespace bitcoin_miner