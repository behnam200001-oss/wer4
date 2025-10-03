#pragma once
#ifndef SECP256K1_WRAPPER_H
#define SECP256K1_WRAPPER_H

#include <vector>
#include <memory>
#include <secp256k1.h>

namespace bitcoin_miner {

class Secp256k1Wrapper {
public:
    Secp256k1Wrapper();
    ~Secp256k1Wrapper();
    
    // غیرقابل کپی
    Secp256k1Wrapper(const Secp256k1Wrapper&) = delete;
    Secp256k1Wrapper& operator=(const Secp256k1Wrapper&) = delete;
    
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
    
    // اعتبارسنجی امضا
    bool verify_signature(
        const std::vector<uint8_t>& message,
        const std::vector<uint8_t>& signature,
        const std::vector<uint8_t>& public_key);
    
    // بازیابی کلید عمومی از امضا
    bool recover_public_key(
        const std::vector<uint8_t>& message,
        const std::vector<uint8_t>& signature,
        int recovery_id,
        std::vector<uint8_t>& public_key);

private:
    secp256k1_context* ctx_;
    
    // توابع کمکی
    bool initialize_context();
    void cleanup_context();
};

} // namespace bitcoin_miner

#endif // SECP256K1_WRAPPER_H