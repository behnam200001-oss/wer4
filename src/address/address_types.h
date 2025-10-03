#pragma once
#ifndef ADDRESS_TYPES_H
#define ADDRESS_TYPES_H

#include <string>

namespace bitcoin_miner {

enum class AddressType {
    P2PKH,
    P2SH, 
    BECH32,
    BECH32M,
    UNKNOWN
};

// تابع تبدیل AddressType به string
inline std::string address_type_to_string(AddressType type) {
    switch (type) {
        case AddressType::P2PKH: return "P2PKH";
        case AddressType::P2SH: return "P2SH";
        case AddressType::BECH32: return "BECH32";
        case AddressType::BECH32M: return "BECH32M";
        case AddressType::UNKNOWN: return "UNKNOWN";
        default: return "UNKNOWN";
    }
}

} // namespace bitcoin_miner

#endif // ADDRESS_TYPES_H