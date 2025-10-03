#pragma once
#ifndef ADVANCED_LOGGER_H
#define ADVANCED_LOGGER_H

#include <string>
#include <iostream>
#include <chrono>
#include <iomanip>
#include <sstream>
#include <type_traits>
#include "../address/address_types.h"

namespace bitcoin_miner {

class Logger {
public:
    enum Level { 
        DEBUG = 0,
        INFO = 1, 
        WARNING = 2, 
        ERROR = 3, 
        CRITICAL = 4 
    };
    
    static void initialize(const std::string& log_file = "", Level level = INFO) {
        current_level = level;
        initialized = true;
    }
    
    static void shutdown() {
        initialized = false;
    }
    
    static void set_log_level(Level level) {
        current_level = level;
    }
    
    static Level get_log_level() {
        return current_level;
    }
    
    // Template functions for formatted logging
    template<typename... Args>
    static void debug(const std::string& format, Args... args) { 
        if (initialized && current_level <= DEBUG) {
            log("DEBUG", format_string(format, args...)); 
        }
    }
    
    template<typename... Args>
    static void info(const std::string& format, Args... args) { 
        if (initialized && current_level <= INFO) {
            log("INFO", format_string(format, args...)); 
        }
    }
    
    template<typename... Args>
    static void warning(const std::string& format, Args... args) { 
        if (initialized && current_level <= WARNING) {
            log("WARNING", format_string(format, args...)); 
        }
    }
    
    template<typename... Args>
    static void error(const std::string& format, Args... args) { 
        if (initialized && current_level <= ERROR) {
            log("ERROR", format_string(format, args...)); 
        }
    }
    
    template<typename... Args>
    static void critical(const std::string& format, Args... args) { 
        if (initialized && current_level <= CRITICAL) {
            log("CRITICAL", format_string(format, args...)); 
        }
    }

private:
    // Correct string formatting function
    template<typename... Args>
    static std::string format_string(const std::string& format, Args... args) {
        std::string result = format;
        size_t current_pos = 0;
        
        // Lambda to replace each {} sequentially
        auto replace_next = [&](const auto& arg) {
            // Find the next {}
            size_t pos = result.find("{}", current_pos);
            if (pos != std::string::npos) {
                std::string str_arg = to_string(arg);
                result.replace(pos, 2, str_arg);
                current_pos = pos + str_arg.length(); // Move position after replacement
            }
        };
        
        // Apply replacement for all arguments in order
        (replace_next(args), ...);
        
        return result;
    }
    
    // Convert various types to string
    template<typename T>
    static std::string to_string(const T& value) {
        if constexpr (std::is_arithmetic_v<T> && !std::is_same_v<T, char>) {
            return std::to_string(value);
        } else if constexpr (std::is_same_v<T, std::string>) {
            return value;
        } else if constexpr (std::is_same_v<T, const char*>) {
            return std::string(value);
        } else if constexpr (std::is_same_v<T, char>) {
            return std::string(1, value);
        } else if constexpr (std::is_same_v<T, bool>) {
            return value ? "true" : "false";
        } else if constexpr (std::is_same_v<T, AddressType>) {
            return address_type_to_string(value);  // استفاده از تابع تعریف شده
        } else {
            // Fallback for other types
            std::stringstream ss;
            ss << value;
            return ss.str();
        }
    }
    
    static void log(const std::string& level, const std::string& msg) {
        auto now = std::chrono::system_clock::now();
        auto time_t = std::chrono::system_clock::to_time_t(now);
        auto ms = std::chrono::duration_cast<std::chrono::milliseconds>(
            now.time_since_epoch()) % 1000;
        
        std::stringstream ss;
        ss << std::put_time(std::localtime(&time_t), "%Y-%m-%d %H:%M:%S");
        ss << "." << std::setfill('0') << std::setw(3) << ms.count();
        ss << " [" << level << "] " << msg;
        
        std::cout << ss.str() << std::endl;
    }
    
    static Level current_level;
    static bool initialized;
};

// Initialize static members
Logger::Level Logger::current_level = Logger::INFO;
bool Logger::initialized = false;

} // namespace bitcoin_miner

#endif // ADVANCED_LOGGER_H
