#pragma once
#ifndef ADVANCED_SECP256K1_H
#define ADVANCED_SECP256K1_H

#include <vector>
#include <memory>
#include "secp256k1_wrapper.h"

namespace bitcoin_miner {

class AdvancedSecp256k1 {
public:
    AdvancedSecp256k1();
    ~AdvancedSecp256k1();
    
    // غیرقابل کپی
    AdvancedSecp256k1(const AdvancedSecp256k1&) = delete;
    AdvancedSecp256k1& operator=(const AdvancedSecp256k1&) = delete;
    
    // تولید کلید عمومی از کلید خصوصی
    std::vector<uint8_t> generate_public_key(
        const std::vector<uint8_t>& private_key, 
        bool compressed = true);
    
    // تولید کلیدهای عمومی به صورت دسته‌ای
    std::vector<std::vector<uint8_t>> generate_public_keys(
        const std::vector<std::vector<uint8_t>>& private_keys, 
        bool compressed = true);
    
    // اعتبارسنجی کلید خصوصی
    bool validate_private_key(const std::vector<uint8_t>& private_key);
    
    // توابع اضافی برای عملکرد بالا
    bool initialize_gpu_context();
    void cleanup_gpu_context();
    
    // آمار و اطلاعات
    void print_performance_stats() const;

private:
    std::unique_ptr<Secp256k1Wrapper> wrapper_;
    bool gpu_initialized_;
    
    // متدهای داخلی
    void log_performance(const std::string& operation, double duration_ms) const;
};

} // namespace bitcoin_miner

#endif // ADVANCED_SECP256K1_H