#pragma once
#ifndef MINING_RESULT_H
#define MINING_RESULT_H

#include <string>
#include <vector>
#include <cstdint>
#include <chrono>
#include "../address/address_types.h" // اضافه کردن این include

namespace bitcoin_miner {

// حذف enum AddressType از این فایل چون در address_types.h تعریف شده است

struct MiningResult {
    // اطلاعات پایه
    std::string address;
    std::string private_key_hex;
    std::vector<uint8_t> private_key_bytes;
    std::string private_key_wif;
    std::string private_key_wif_compressed;
    
    // کلیدهای عمومی
    std::string public_key_compressed_hex;
    std::string public_key_uncompressed_hex;
    
    // انواع آدرس
    std::string address_p2pkh;
    std::string address_p2sh;
    std::string address_bech32;
    std::string address_bech32m;
    AddressType address_type; // استفاده از enum تعریف شده در address_types.h
    
    // متادیتا
    uint64_t timestamp;
    uint32_t nonce;
    bool is_valid;
    bool verified;
    std::string source_batch;
    int gpu_device_id;
    std::string worker_thread_id;
    
    // سازنده‌ها
    MiningResult() 
        : address_type(AddressType::UNKNOWN),
          timestamp(0),
          nonce(0),
          is_valid(false),
          verified(false),
          gpu_device_id(-1) {
        timestamp = std::chrono::duration_cast<std::chrono::seconds>(
            std::chrono::system_clock::now().time_since_epoch()).count();
    }
    
    // سازنده‌های قدیمی برای سازگاری
    MiningResult(const std::string& addr, const std::string& priv_hex, 
                 bool valid = true)
        : address(addr), private_key_hex(priv_hex), is_valid(valid),
          address_type(AddressType::UNKNOWN), timestamp(0), nonce(0),
          verified(false), gpu_device_id(-1) {
        private_key_bytes.resize(32);
        timestamp = std::chrono::duration_cast<std::chrono::seconds>(
            std::chrono::system_clock::now().time_since_epoch()).count();
    }
    
    MiningResult(const std::string& addr, const std::string& priv_hex, 
                 const std::vector<uint8_t>& priv_bytes, bool valid = true)
        : address(addr), private_key_hex(priv_hex), 
          private_key_bytes(priv_bytes), is_valid(valid),
          address_type(AddressType::UNKNOWN), timestamp(0), nonce(0),
          verified(false), gpu_device_id(-1) {
        timestamp = std::chrono::duration_cast<std::chrono::seconds>(
            std::chrono::system_clock::now().time_since_epoch()).count();
    }
};

} // namespace bitcoin_miner

#endif // MINING_RESULT_H