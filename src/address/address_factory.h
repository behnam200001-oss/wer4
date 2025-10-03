#pragma once
#ifndef ADDRESS_FACTORY_H
#define ADDRESS_FACTORY_H

#include <memory>
#include <string>
#include <vector>
#include <cstdint>

namespace bitcoin_miner {

class AddressFactory {
public:
    AddressFactory();
    ~AddressFactory();

    // متد اصلی برای تولید آدرس بیتکوین
    std::string generate_address(const std::vector<uint8_t>& public_key);
    
    // متدهای کمکی برای انواع مختلف آدرس‌ها
    std::string generate_p2pkh_address(const std::vector<uint8_t>& public_key);
    std::string generate_p2sh_address(const std::vector<uint8_t>& script_hash);
    std::string generate_bech32_address(const std::vector<uint8_t>& witness_program);
    
    // متدهای اعتبارسنجی
    bool validate_address(const std::string& address);
    bool validate_p2pkh_address(const std::string& address);
    
    // متدهای تبدیل
    std::vector<uint8_t> address_to_hash160(const std::string& address);
    std::string hash160_to_address(const std::vector<uint8_t>& hash160, uint8_t version = 0x00);

private:
    // پیاده‌سازی خصوصی با استفاده از الگوی Pimpl
    class Impl;
    std::unique_ptr<Impl> impl;
    
    // متدهای داخلی برای محاسبات هش
    std::vector<uint8_t> sha256(const std::vector<uint8_t>& data);
    std::vector<uint8_t> ripemd160(const std::vector<uint8_t>& data);
    std::vector<uint8_t> hash160(const std::vector<uint8_t>& data);
    
    // متد داخلی برای Base58 encoding
    std::string base58_encode(const std::vector<uint8_t>& data);
    std::vector<uint8_t> base58_decode(const std::string& data);
    
    // متد داخلی برای محاسبه checksum
    std::vector<uint8_t> calculate_checksum(const std::vector<uint8_t>& data);
};

} // namespace bitcoin_miner

#endif // ADDRESS_FACTORY_H