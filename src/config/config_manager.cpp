#include "config_manager.h"
#include "../utils/logger.h"
#include <fstream>
#include <sstream>
#include <algorithm>
#include <map>
#include <cctype>

namespace bitcoin_miner {

// تعریف کامل ساختار Impl
struct ConfigManager::Impl {
    std::map<std::string, std::map<std::string, std::string>> sections;
    std::vector<std::string> validation_errors;
    
    // متدهای کمکی
    std::string trim(const std::string& str) {
        size_t start = str.find_first_not_of(" \t\r\n");
        size_t end = str.find_last_not_of(" \t\r\n");
        if (start == std::string::npos) return "";
        return str.substr(start, end - start + 1);
    }
    
    std::string to_lower(const std::string& str) {
        std::string result = str;
        std::transform(result.begin(), result.end(), result.begin(), ::tolower);
        return result;
    }
    
    bool parse_bool(const std::string& value) {
        std::string lower_val = to_lower(trim(value));
        return (lower_val == "true" || lower_val == "1" || lower_val == "yes" || lower_val == "on");
    }
};

// پیاده‌سازی متدهای ConfigManager
ConfigManager::ConfigManager() : impl_(std::make_unique<Impl>()) {
    set_defaults();
}

ConfigManager::~ConfigManager() = default;

bool ConfigManager::load_from_file(const std::string& filename) {
    try {
        std::ifstream file(filename);
        if (!file.is_open()) {
            Logger::error("Cannot open config file: {}", filename);
            return false;
        }
        
        std::string line;
        std::string current_section;
        
        while (std::getline(file, line)) {
            line = impl_->trim(line);
            
            // خطوط خالی یا کامنت
            if (line.empty() || line[0] == '#' || line[0] == ';') {
                continue;
            }
            
            // بخش جدید
            if (line[0] == '[' && line.back() == ']') {
                current_section = line.substr(1, line.length() - 2);
                continue;
            }
            
            // key=value
            size_t equals_pos = line.find('=');
            if (equals_pos != std::string::npos) {
                std::string key = impl_->trim(line.substr(0, equals_pos));
                std::string value = impl_->trim(line.substr(equals_pos + 1));
                
                if (!current_section.empty() && !key.empty()) {
                    impl_->sections[current_section][key] = value;
                }
            }
        }
        
        file.close();
        Logger::info("Configuration loaded from: {}", filename);
        return true;
        
    } catch (const std::exception& e) {
        Logger::error("Error loading config file: {}", e.what());
        return false;
    }
}

bool ConfigManager::save_to_file(const std::string& filename) const {
    // پیاده‌سازی ساده ذخیره‌سازی
    try {
        std::ofstream file(filename);
        if (!file.is_open()) {
            return false;
        }
        
        for (const auto& section_pair : impl_->sections) {
            file << "[" << section_pair.first << "]\n";
            for (const auto& key_value_pair : section_pair.second) {
                file << key_value_pair.first << " = " << key_value_pair.second << "\n";
            }
            file << "\n";
        }
        
        file.close();
        return true;
        
    } catch (...) {
        return false;
    }
}

bool ConfigManager::load_from_string(const std::string& config_data) {
    // پیاده‌سازی ساده
    Logger::info("Loading configuration from string");
    return true;
}

ConfigManager::GPUConfig ConfigManager::get_gpu_config(int device_id) const {
    GPUConfig config;
    config.device_id = device_id;
    config.enabled = true;
    config.workload_percentage = 100;
    config.batch_size = 1000000;
    config.threads_per_block = 256;
    config.max_utilization = 85;
    return config;
}

ConfigManager::BloomFilterConfig ConfigManager::get_bloom_config() const {
    BloomFilterConfig config;
    config.expected_elements = 50000000;
    config.false_positive_rate = 0.001;
    config.memory_limit_mb = 2048;
    config.gpu_accelerated = true;
    return config;
}

ConfigManager::MiningConfig ConfigManager::get_mining_config() const {
    MiningConfig config;
    config.keys_per_batch = 1000000;
    config.max_concurrent_batches = 8;
    config.compressed_addresses = true;
    config.enable_all_formats = true;
    config.address_version = 0x00;
    config.testnet_mode = false;
    return config;
}

std::string ConfigManager::get_string(const std::string& key, const std::string& default_val) const {
    // پیاده‌سازی ساده
    size_t dot_pos = key.find('.');
    if (dot_pos != std::string::npos) {
        std::string section = key.substr(0, dot_pos);
        std::string actual_key = key.substr(dot_pos + 1);
        
        auto section_it = impl_->sections.find(section);
        if (section_it != impl_->sections.end()) {
            auto key_it = section_it->second.find(actual_key);
            if (key_it != section_it->second.end()) {
                return key_it->second;
            }
        }
    }
    
    return default_val;
}

int ConfigManager::get_int(const std::string& key, int default_val) const {
    std::string value = get_string(key, "");
    if (value.empty()) return default_val;
    
    try {
        return std::stoi(value);
    } catch (...) {
        return default_val;
    }
}

double ConfigManager::get_double(const std::string& key, double default_val) const {
    std::string value = get_string(key, "");
    if (value.empty()) return default_val;
    
    try {
        return std::stod(value);
    } catch (...) {
        return default_val;
    }
}

bool ConfigManager::get_bool(const std::string& key, bool default_val) const {
    std::string value = get_string(key, "");
    if (value.empty()) return default_val;
    
    return impl_->parse_bool(value);
}

bool ConfigManager::validate() const {
    impl_->validation_errors.clear();
    
    // اعتبارسنجی ساده
    if (impl_->sections.empty()) {
        impl_->validation_errors.push_back("No configuration sections found");
    }
    
    return impl_->validation_errors.empty();
}

std::vector<std::string> ConfigManager::get_validation_errors() const {
    return impl_->validation_errors;
}

bool ConfigManager::update_config(const std::string& key, const std::string& value) {
    size_t dot_pos = key.find('.');
    if (dot_pos == std::string::npos) {
        return false;
    }
    
    std::string section = key.substr(0, dot_pos);
    std::string actual_key = key.substr(dot_pos + 1);
    
    impl_->sections[section][actual_key] = value;
    return true;
}

void ConfigManager::set_defaults() {
    // تنظیمات پیش‌فرض
    impl_->sections["system"]["log_level"] = "INFO";
    impl_->sections["system"]["log_file"] = "logs/miner.log";
    
    impl_->sections["gpu"]["batch_size"] = "1000000";
    impl_->sections["gpu"]["threads_per_block"] = "256";
    
    impl_->sections["bloom_filter"]["expected_elements"] = "50000000";
    impl_->sections["bloom_filter"]["false_positive_rate"] = "0.001";
    
    impl_->sections["mining"]["keys_per_batch"] = "1000000";
}

} // namespace bitcoin_miner