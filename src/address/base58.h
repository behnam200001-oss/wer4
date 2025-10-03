#pragma once
#ifndef ADVANCED_BASE58_H
#define ADVANCED_BASE58_H

#include <string>
#include <vector>
#include <cstdint>

namespace bitcoin_miner {

class Base58 {
public:
    static std::string encode(const std::vector<uint8_t>& data);
    static std::vector<uint8_t> decode(const std::string& base58);
    static std::string encode_check(const std::vector<uint8_t>& data);
    static std::vector<uint8_t> decode_check(const std::string& base58);
    static bool validate(const std::string& base58);
    
private:
    static const char* ALPHABET;
    static const int8_t MAP[128];
    static bool is_space(char c);
};

} // namespace bitcoin_miner

#endif // ADVANCED_BASE58_H