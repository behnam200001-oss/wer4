#pragma once
#ifndef ADVANCED_RESULT_MANAGER_H
#define ADVANCED_RESULT_MANAGER_H

#include "../core/mining_result.h"
#include <string>
#include <vector>
#include <memory>
#include <atomic>
#include <mutex>
#include <map>

namespace bitcoin_miner {

class AdvancedResultManager {
public:
    struct StorageConfig {
        bool auto_save{true};
        size_t max_memory_results{1000};
        size_t backup_interval_hours{24};
        bool compression_enabled{true};
        std::string output_format{"json"};
        std::string storage_path{"outputs/results"};
        bool enable_real_time_sync{true};
    };
    
    struct StorageStats {
        size_t total_results{0};
        size_t valid_matches{0};
        size_t false_positives{0};
        size_t memory_usage_bytes{0};
        size_t disk_usage_bytes{0};
        std::chrono::system_clock::time_point last_backup;
        std::map<std::string, size_t> address_type_counts;
    };
    
    AdvancedResultManager();
    ~AdvancedResultManager();
    
    // حذف مقدار پیش‌فرض از اینجا
    bool initialize(const StorageConfig& config);
    void shutdown();
    
    void save_result(const MiningResult& result);
    void save_results_batch(const std::vector<MiningResult>& results);
    
    std::vector<MiningResult> load_recent_results(size_t max_count = 100) const;
    std::vector<MiningResult> search_results(const std::string& query) const;
    bool contains_address(const std::string& address) const;
    
    StorageStats get_storage_stats() const;
    bool backup_storage(const std::string& backup_path = "") const;
    bool restore_from_backup(const std::string& backup_path);
    
    void set_auto_save(bool enabled);
    bool get_auto_save() const;
    
    void set_compression(bool enabled);
    bool get_compression() const;

private:
    mutable std::mutex mutex_;
    StorageConfig config_;
    StorageStats stats_;
    std::vector<MiningResult> results_;
    std::atomic<bool> initialized_{false};
    std::atomic<bool> shutdown_requested_{false};
    
    void auto_save_if_needed();
    bool save_to_disk(const std::string& filename) const;
    bool load_from_disk(const std::string& filename);
    void update_stats();
    std::string generate_backup_filename() const;
};

} // namespace bitcoin_miner

#endif // ADVANCED_RESULT_MANAGER_H
