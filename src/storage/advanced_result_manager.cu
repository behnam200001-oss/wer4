#include "advanced_result_manager.h"
#include "../utils/logger.h"
#include "../utils/format_utils.h"
#include <fstream>
#include <sstream>
#include <iomanip>
#include <chrono>
#include <algorithm>
#include <sqlite3.h>
#include <openssl/sha.h>

namespace bitcoin_miner {

class AdvancedResultManager::Impl {
public:
    Impl() : initialized(false), auto_save(true), total_results(0) {}
    
    ~Impl() {
        shutdown();
    }
    
    bool initialize(const StorageConfig& config) {
        if (initialized) {
            Logger::warning("Result manager already initialized");
            return true;
        }
        
        try {
            this->config = config;
            
            // ایجاد دایرکتوری‌های مورد نیاز
            std::string command = "mkdir -p " + config.storage_path;
            system(command.c_str());
            system("mkdir -p outputs/backups");
            
            // راه‌اندازی پایگاه داده
            if (!initialize_database()) {
                return false;
            }
            
            // راه‌اندازی سیستم فایل
            results_file = config.storage_path + "/mining_results.db";
            backup_file = "outputs/backups/results_backup.db";
            
            // بارگیری نتایج موجود
            load_existing_results();
            
            initialized = true;
            Logger::info("Advanced result manager initialized: {}", config.storage_path);
            return true;
            
        } catch (const std::exception& e) {
            Logger::error("Result manager initialization failed: {}", e.what());
            return false;
        }
    }
    
    void shutdown() {
        if (!initialized) return;
        
        if (auto_save) {
            save_to_database();
        }
        
        if (database) {
            sqlite3_close(database);
            database = nullptr;
        }
        
        initialized = false;
        Logger::info("Result manager shutdown completed");
    }
    
    void save_result(const MiningResult& result) {
        if (!initialized) return;
        
        std::lock_guard<std::mutex> lock(storage_mutex);
        
        try {
            // اعتبارسنجی نتیجه
            if (!validate_result(result)) {
                Logger::warning("Invalid result skipped: {}", result.address);
                return;
            }
            
            // بررسی duplicate
            if (address_index.find(result.address) != address_index.end()) {
                Logger::debug("Duplicate address skipped: {}", result.address);
                return;
            }
            
            // افزودن به حافظه
            memory_results.push_back(result);
            address_index.insert(result.address);
            total_results++;
            
            // به‌روزرسانی آمار
            update_stats(result);
            
            // ذخیره در پایگاه داده
            save_to_database(result);
            
            // ذخیره‌سازی خودکار
            if (auto_save && total_results % 100 == 0) {
                perform_auto_save();
            }
            
            // مدیریت حافظه
            if (memory_results.size() > config.max_memory_results) {
                remove_oldest_results(100);
            }
            
            Logger::debug("Result saved: {} (Total: {})", result.address, total_results);
            
        } catch (const std::exception& e) {
            Logger::error("Failed to save result: {}", e.what());
        }
    }
    
    void save_results_batch(const std::vector<MiningResult>& results) {
        if (!initialized || results.empty()) return;
        
        std::lock_guard<std::mutex> lock(storage_mutex);
        
        try {
            size_t valid_count = 0;
            
            for (const auto& result : results) {
                if (validate_result(result) && address_index.find(result.address) == address_index.end()) {
                    memory_results.push_back(result);
                    address_index.insert(result.address);
                    valid_count++;
                    update_stats(result);
                    save_to_database(result);
                }
            }
            
            total_results += valid_count;
            
            if (auto_save) {
                perform_auto_save();
            }
            
            Logger::info("Saved {} results in batch (Total: {})", valid_count, total_results);
            
        } catch (const std::exception& e) {
            Logger::error("Failed to save results batch: {}", e.what());
        }
    }
    
    std::vector<MiningResult> load_recent_results(size_t max_count) const {
        std::lock_guard<std::mutex> lock(storage_mutex);
        
        std::vector<MiningResult> results;
        size_t count = std::min(memory_results.size(), max_count);
        
        if (count > 0) {
            auto start_it = memory_results.rbegin();
            std::advance(start_it, memory_results.size() - count);
            
            for (auto it = start_it; it != memory_results.rend(); ++it) {
                results.push_back(*it);
            }
        }
        
        return results;
    }
    
    std::vector<MiningResult> search_results(const std::string& query) const {
        std::lock_guard<std::mutex> lock(storage_mutex);
        
        std::vector<MiningResult> results;
        
        for (const auto& result : memory_results) {
            if (result.address.find(query) != std::string::npos ||
                result.private_key_hex.find(query) != std::string::npos ||
                result.address_type.find(query) != std::string::npos) {
                results.push_back(result);
            }
        }
        
        return results;
    }
    
    bool contains_address(const std::string& address) const {
        std::lock_guard<std::mutex> lock(storage_mutex);
        return address_index.find(address) != address_index.end();
    }
    
    StorageStats get_storage_stats() const {
        std::lock_guard<std::mutex> lock(storage_mutex);
        return current_stats;
    }
    
    void export_to_file(const std::string& filename, const std::string& format) const {
        std::lock_guard<std::mutex> lock(storage_mutex);
        
        try {
            std::ofstream file(filename);
            if (!file.is_open()) {
                Logger::error("Cannot create export file: {}", filename);
                return;
            }
            
            if (format == "json") {
                export_to_json(file);
            } else if (format == "csv") {
                export_to_csv(file);
            } else if (format == "txt") {
                export_to_txt(file);
            } else {
                Logger::error("Unsupported export format: {}", format);
                return;
            }
            
            file.close();
            Logger::info("Exported {} results to {} ({})", memory_results.size(), filename, format);
            
        } catch (const std::exception& e) {
            Logger::error("Failed to export results: {}", e.what());
        }
    }
    
    bool backup_database(const std::string& backup_path) const {
        std::lock_guard<std::mutex> lock(storage_mutex);
        
        try {
            std::string actual_backup_path = backup_path.empty() ? 
                "outputs/backups/results_backup_" + 
                std::to_string(std::chrono::duration_cast<std::chrono::seconds>(
                    std::chrono::system_clock::now().time_since_epoch()).count()) + ".db" 
                : backup_path;
            
            // کپی فایل پایگاه داده
            std::ifstream src(results_file, std::ios::binary);
            std::ofstream dst(actual_backup_path, std::ios::binary);
            
            if (!src.is_open() || !dst.is_open()) {
                Logger::error("Cannot create backup: {}", actual_backup_path);
                return false;
            }
            
            dst << src.rdbuf();
            
            src.close();
            dst.close();
            
            Logger::info("Database backed up to: {} ({} results)", actual_backup_path, total_results);
            return true;
            
        } catch (const std::exception& e) {
            Logger::error("Failed to backup database: {}", e.what());
            return false;
        }
    }
    
    void set_auto_save(bool enabled) {
        auto_save = enabled;
        Logger::info("Auto-save {}", enabled ? "enabled" : "disabled");
    }
    
    void set_compression(bool enabled) {
        config.compression_enabled = enabled;
        Logger::info("Compression {}", enabled ? "enabled" : "disabled");
    }
    
    void set_output_format(const std::string& format) {
        config.output_format = format;
        Logger::info("Output format set to: {}", format);
    }

private:
    bool initialized;
    StorageConfig config;
    std::atomic<bool> auto_save;
    std::atomic<size_t> total_results;
    
    mutable std::mutex storage_mutex;
    std::vector<MiningResult> memory_results;
    std::unordered_set<std::string> address_index;
    StorageStats current_stats;
    
    std::string results_file;
    std::string backup_file;
    sqlite3* database{nullptr};
    
    bool initialize_database() {
        int rc = sqlite3_open(results_file.c_str(), &database);
        if (rc != SQLITE_OK) {
            Logger::error("Cannot open database: {}", sqlite3_errmsg(database));
            return false;
        }
        
        const char* create_table_sql = 
            "CREATE TABLE IF NOT EXISTS mining_results ("
            "id INTEGER PRIMARY KEY AUTOINCREMENT,"
            "timestamp INTEGER NOT NULL,"
            "address TEXT UNIQUE NOT NULL,"
            "private_key_hex TEXT NOT NULL,"
            "private_key_wif TEXT,"
            "private_key_wif_compressed TEXT,"
            "public_key_compressed_hex TEXT,"
            "public_key_uncompressed_hex TEXT,"
            "address_p2pkh TEXT,"
            "address_p2sh TEXT,"
            "address_bech32 TEXT,"
            "address_bech32m TEXT,"
            "address_type TEXT,"
            "nonce INTEGER,"
            "is_valid BOOLEAN NOT NULL,"
            "verified BOOLEAN DEFAULT 0,"
            "source_batch TEXT,"
            "gpu_device_id INTEGER,"
            "worker_thread_id TEXT,"
            "created_at DATETIME DEFAULT CURRENT_TIMESTAMP,"
            "INDEX idx_address (address),"
            "INDEX idx_timestamp (timestamp),"
            "INDEX idx_valid (is_valid)"
            ");";
        
        rc = sqlite3_exec(database, create_table_sql, nullptr, nullptr, nullptr);
        if (rc != SQLITE_OK) {
            Logger::error("Cannot create table: {}", sqlite3_errmsg(database));
            sqlite3_close(database);
            database = nullptr;
            return false;
        }
        
        Logger::info("Database initialized: {}", results_file);
        return true;
    }
    
    void load_existing_results() {
        if (!database) return;
        
        const char* select_sql = "SELECT COUNT(*) FROM mining_results;";
        sqlite3_stmt* stmt;
        
        int rc = sqlite3_prepare_v2(database, select_sql, -1, &stmt, nullptr);
        if (rc != SQLITE_OK) {
            Logger::error("Failed to prepare SQL statement: {}", sqlite3_errmsg(database));
            return;
        }
        
        if (sqlite3_step(stmt) == SQLITE_ROW) {
            total_results = sqlite3_column_int(stmt, 0);
        }
        
        sqlite3_finalize(stmt);
        Logger::info("Loaded {} existing results from database", total_results);
    }
    
    bool validate_result(const MiningResult& result) const {
        if (result.address.empty() || result.private_key_hex.empty()) {
            return false;
        }
        
        if (result.address.length() < 26 || result.address.length() > 35) {
            return false;
        }
        
        if (result.private_key_hex.length() != 64) {
            return false;
        }
        
        return true;
    }
    
    void update_stats(const MiningResult& result) {
        current_stats.total_results = total_results;
        
        if (result.is_valid) {
            current_stats.valid_matches++;
        } else {
            current_stats.false_positives++;
        }
        
        current_stats.memory_usage_bytes = memory_results.size() * sizeof(MiningResult);
        current_stats.address_type_counts[result.address_type]++;
    }
    
    void save_to_database(const MiningResult& result) {
        if (!database) return;
        
        const char* insert_sql = 
            "INSERT OR REPLACE INTO mining_results "
            "(timestamp, address, private_key_hex, private_key_wif, private_key_wif_compressed, "
            "public_key_compressed_hex, public_key_uncompressed_hex, address_p2pkh, address_p2sh, "
            "address_bech32, address_bech32m, address_type, nonce, is_valid, verified, "
            "source_batch, gpu_device_id, worker_thread_id) "
            "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);";
        
        sqlite3_stmt* stmt;
        int rc = sqlite3_prepare_v2(database, insert_sql, -1, &stmt, nullptr);
        if (rc != SQLITE_OK) {
            Logger::error("Failed to prepare insert statement: {}", sqlite3_errmsg(database));
            return;
        }
        
        sqlite3_bind_int64(stmt, 1, result.timestamp);
        sqlite3_bind_text(stmt, 2, result.address.c_str(), -1, SQLITE_STATIC);
        sqlite3_bind_text(stmt, 3, result.private_key_hex.c_str(), -1, SQLITE_STATIC);
        sqlite3_bind_text(stmt, 4, result.private_key_wif.c_str(), -1, SQLITE_STATIC);
        sqlite3_bind_text(stmt, 5, result.private_key_wif_compressed.c_str(), -1, SQLITE_STATIC);
        sqlite3_bind_text(stmt, 6, result.public_key_compressed_hex.c_str(), -1, SQLITE_STATIC);
        sqlite3_bind_text(stmt, 7, result.public_key_uncompressed_hex.c_str(), -1, SQLITE_STATIC);
        sqlite3_bind_text(stmt, 8, result.address_p2pkh.c_str(), -1, SQLITE_STATIC);
        sqlite3_bind_text(stmt, 9, result.address_p2sh.c_str(), -1, SQLITE_STATIC);
        sqlite3_bind_text(stmt, 10, result.address_bech32.c_str(), -1, SQLITE_STATIC);
        sqlite3_bind_text(stmt, 11, result.address_bech32m.c_str(), -1, SQLITE_STATIC);
        sqlite3_bind_text(stmt, 12, result.address_type.c_str(), -1, SQLITE_STATIC);
        sqlite3_bind_int64(stmt, 13, result.nonce);
        sqlite3_bind_int(stmt, 14, result.is_valid ? 1 : 0);
        sqlite3_bind_int(stmt, 15, result.verified ? 1 : 0);
        sqlite3_bind_text(stmt, 16, result.source_batch.c_str(), -1, SQLITE_STATIC);
        sqlite3_bind_int(stmt, 17, result.gpu_device_id);
        sqlite3_bind_text(stmt, 18, result.worker_thread_id.c_str(), -1, SQLITE_STATIC);
        
        rc = sqlite3_step(stmt);
        if (rc != SQLITE_DONE) {
            Logger::error("Failed to insert result: {}", sqlite3_errmsg(database));
        }
        
        sqlite3_finalize(stmt);
    }
    
    void perform_auto_save() {
        // در این پیاده‌سازی، داده‌ها بلافاصله در پایگاه داده ذخیره می‌شوند
        // این تابع می‌تواند برای عملیات اضافی مانند compaction استفاده شود
        sqlite3_exec(database, "PRAGMA wal_checkpoint;", nullptr, nullptr, nullptr);
    }
    
    void remove_oldest_results(size_t count) {
        if (memory_results.size() <= count) return;
        
        for (size_t i = 0; i < count; i++) {
            const auto& oldest = memory_results[i];
            address_index.erase(oldest.address);
        }
        
        memory_results.erase(memory_results.begin(), memory_results.begin() + count);
        Logger::debug("Removed {} oldest results from memory", count);
    }
    
    void export_to_json(std::ofstream& file) const {
        file << "{\n";
        file << "  \"mining_results\": [\n";
        
        for (size_t i = 0; i < memory_results.size(); ++i) {
            const auto& result = memory_results[i];
            file << "    {\n";
            file << "      \"timestamp\": " << result.timestamp << ",\n";
            file << "      \"address\": \"" << result.address << "\",\n";
            file << "      \"private_key_hex\": \"" << result.private_key_hex << "\",\n";
            file << "      \"private_key_wif\": \"" << result.private_key_wif << "\",\n";
            file << "      \"address_type\": \"" << result.address_type << "\",\n";
            file << "      \"is_valid\": " << (result.is_valid ? "true" : "false") << ",\n";
            file << "      \"verified\": " << (result.verified ? "true" : "false") << "\n";
            file << "    }";
            
            if (i < memory_results.size() - 1) {
                file << ",";
            }
            file << "\n";
        }
        
        file << "  ],\n";
        file << "  \"metadata\": {\n";
        file << "    \"total_results\": " << total_results << ",\n";
        file << "    \"export_timestamp\": " << std::chrono::duration_cast<std::chrono::seconds>(
            std::chrono::system_clock::now().time_since_epoch()).count() << ",\n";
        file << "    \"valid_matches\": " << current_stats.valid_matches << ",\n";
        file << "    \"false_positives\": " << current_stats.false_positives << "\n";
        file << "  }\n";
        file << "}\n";
    }
    
    void export_to_csv(std::ofstream& file) const {
        file << "timestamp,address,private_key_hex,private_key_wif,address_type,is_valid,verified\n";
        
        for (const auto& result : memory_results) {
            file << result.timestamp << ",";
            file << "\"" << result.address << "\",";
            file << result.private_key_hex << ",";
            file << "\"" << result.private_key_wif << "\",";
            file << result.address_type << ",";
            file << (result.is_valid ? "true" : "false") << ",";
            file << (result.verified ? "true" : "false") << "\n";
        }
    }
    
    void export_to_txt(std::ofstream& file) const {
        file << "Advanced Bitcoin Miner - Results Export\n";
        file << "=======================================\n";
        file << "Total Results: " << total_results << "\n";
        file << "Valid Matches: " << current_stats.valid_matches << "\n";
        file << "False Positives: " << current_stats.false_positives << "\n";
        file << "Export Time: " << FormatUtils::get_current_timestamp() << "\n\n";
        
        for (const auto& result : memory_results) {
            file << "Address: " << result.address << "\n";
            file << "Private Key (Hex): " << result.private_key_hex << "\n";
            file << "Private Key (WIF): " << result.private_key_wif << "\n";
            file << "Type: " << result.address_type << "\n";
            file << "Valid: " << (result.is_valid ? "Yes" : "No") << "\n";
            file << "Verified: " << (result.verified ? "Yes" : "No") << "\n";
            file << "Timestamp: " << result.timestamp << "\n";
            file << "----------------------------------------\n";
        }
    }
};

// پیاده‌سازی متدهای اصلی
AdvancedResultManager::AdvancedResultManager() : impl(new Impl()) {}
AdvancedResultManager::~AdvancedResultManager() = default;

bool AdvancedResultManager::initialize(const StorageConfig& config) {
    return impl->initialize(config);
}

void AdvancedResultManager::shutdown() {
    impl->shutdown();
}

void AdvancedResultManager::save_result(const MiningResult& result) {
    impl->save_result(result);
}

void AdvancedResultManager::save_results_batch(const std::vector<MiningResult>& results) {
    impl->save_results_batch(results);
}

std::vector<MiningResult> AdvancedResultManager::load_recent_results(size_t max_count) const {
    return impl->load_recent_results(max_count);
}

std::vector<MiningResult> AdvancedResultManager::search_results(const std::string& query) const {
    return impl->search_results(query);
}

bool AdvancedResultManager::contains_address(const std::string& address) const {
    return impl->contains_address(address);
}

AdvancedResultManager::StorageStats AdvancedResultManager::get_storage_stats() const {
    return impl->get_storage_stats();
}

void AdvancedResultManager::export_to_file(const std::string& filename, const std::string& format) const {
    impl->export_to_file(filename, format);
}

bool AdvancedResultManager::backup_database(const std::string& backup_path) const {
    return impl->backup_database(backup_path);
}

void AdvancedResultManager::set_auto_save(bool enabled) {
    impl->set_auto_save(enabled);
}

void AdvancedResultManager::set_compression(bool enabled) {
    impl->set_compression(enabled);
}

void AdvancedResultManager::set_output_format(const std::string& format) {
    impl->set_output_format(format);
}

} // namespace bitcoin_miner