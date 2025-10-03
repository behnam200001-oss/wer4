#pragma once
#ifndef ADVANCED_SECP256K1_H
#define ADVANCED_SECP256K1_H

#include <vector>
#include <cstdint>
#include <string>
#include "../address/address_types.h" // اضافه کردن این include

namespace bitcoin_miner {

// تعریف ساختار ECPoint
struct ECPoint {
    uint32_t x[8];
    uint32_t y[8];
};

// حذف enum AddressType از این فایل چون در address_types.h تعریف شده است

class Secp256k1Context {
private:
    static constexpr size_t MAX_BATCH_SIZE = 1000000;
    uint8_t* d_private_keys;
    uint8_t* d_public_keys;
    uint8_t* d_results;

public:
    Secp256k1Context();
    ~Secp256k1Context();
    
    std::vector<std::vector<uint8_t>> generate_public_keys(
        const std::vector<std::vector<uint8_t>>& private_keys, bool compressed = true);
    
    bool validate_private_key(const std::vector<uint8_t>& private_key);
    bool validate_keypair(const std::vector<uint8_t>& private_key, const std::vector<uint8_t>& public_key);

    // متدهای جدید برای تولید کلید عمومی و آدرس
    bool private_key_to_public_key(
        const std::vector<uint8_t>& private_key,
        std::vector<uint8_t>& public_key_compressed,
        std::vector<uint8_t>& public_key_uncompressed);
    
    std::string public_key_to_address(
        const std::vector<uint8_t>& public_key,
        AddressType address_type); // استفاده از enum تعریف شده در address_types.h

private:
    void cleanup();
};

} // namespace bitcoin_miner

#endif