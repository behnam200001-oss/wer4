#include "address_factory.h"
#include <cstring>
#include <stdexcept>
#include <algorithm>
#include <openssl/sha.h>
#include <openssl/ripemd.h>
#include "../utils/logger.h"

namespace bitcoin_miner {

// تعریف کامل کلاس پیاده‌سازی خصوصی
class AddressFactory::Impl {
public:
    Impl() {
        Logger::debug("AddressFactory::Impl initialized");
    }
    
    ~Impl() {
        Logger::debug("AddressFactory::Impl destroyed");
    }
    
    // تولید آدرس P2PKH استاندارد
    std::string generate_p2pkh_address(const std::vector<uint8_t>& public_key) {
        if (public_key.empty()) {
            throw std::invalid_argument("Public key cannot be empty");
        }
        
        // مرحله 1: محاسبه hash160 (SHA-256 + RIPEMD-160)
        std::vector<uint8_t> hash160_value = hash160(public_key);
        
        // مرحله 2: اضافه کردن نسخه (0x00 برای mainnet)
        std::vector<uint8_t> versioned_hash;
        versioned_hash.push_back(0x00); // Mainnet P2PKH
        versioned_hash.insert(versioned_hash.end(), hash160_value.begin(), hash160_value.end());
        
        // مرحله 3: محاسبه checksum
        std::vector<uint8_t> checksum = calculate_checksum(versioned_hash);
        
        // مرحله 4: اضافه کردن checksum
        versioned_hash.insert(versioned_hash.end(), checksum.begin(), checksum.end());
        
        // مرحله 5: Base58 encoding
        return base58_encode(versioned_hash);
    }
    
    // تولید آدرس P2SH
    std::string generate_p2sh_address(const std::vector<uint8_t>& script_hash) {
        if (script_hash.size() != 20) {
            throw std::invalid_argument("Script hash must be 20 bytes");
        }
        
        // مرحله 1: اضافه کردن نسخه (0x05 برای mainnet P2SH)
        std::vector<uint8_t> versioned_hash;
        versioned_hash.push_back(0x05); // Mainnet P2SH
        versioned_hash.insert(versioned_hash.end(), script_hash.begin(), script_hash.end());
        
        // مرحله 2: محاسبه checksum
        std::vector<uint8_t> checksum = calculate_checksum(versioned_hash);
        
        // مرحله 3: اضافه کردن checksum
        versioned_hash.insert(versioned_hash.end(), checksum.begin(), checksum.end());
        
        // مرحله 4: Base58 encoding
        return base58_encode(versioned_hash);
    }
    
    // تولید آدرس Bech32 (SegWit)
    std::string generate_bech32_address(const std::vector<uint8_t>& witness_program) {
        // پیاده‌سازی ساده شده Bech32
        // در عمل باید از کتابخانه‌های تخصصی استفاده شود
        
        if (witness_program.empty()) {
            throw std::invalid_argument("Witness program cannot be empty");
        }
        
        // برای سادگی، یک پیاده‌سازی نمونه ارائه می‌شود
        std::string hrp = "bc"; // Mainnet Bech32
        std::string data = "1"; // نسخه 1
        
        // تبدیل داده‌ها به فرمت Bech32
        for (uint8_t byte : witness_program) {
            data += "0"; // ساده شده
        }
        
        return hrp + data; // در عمل باید کدگذاری واقعی انجام شود
    }
    
    // اعتبارسنجی آدرس
    bool validate_address(const std::string& address) {
        try {
            // مرحله 1: Base58 decoding
            std::vector<uint8_t> decoded = base58_decode(address);
            
            // مرحله 2: بررسی طول حداقلی (نسخه + hash160 + checksum)
            if (decoded.size() < 25) {
                return false;
            }
            
            // مرحله 3: جدا کردن checksum
            std::vector<uint8_t> payload(decoded.begin(), decoded.end() - 4);
            std::vector<uint8_t> checksum(decoded.end() - 4, decoded.end());
            
            // مرحله 4: محاسبه مجدد checksum
            std::vector<uint8_t> calculated_checksum = calculate_checksum(payload);
            
            // مرحله 5: مقایسه checksum
            return checksum == calculated_checksum;
        } catch (...) {
            return false;
        }
    }
    
    // تبدیل آدرس به hash160
    std::vector<uint8_t> address_to_hash160(const std::string& address) {
        if (!validate_address(address)) {
            throw std::invalid_argument("Invalid Bitcoin address");
        }
        
        std::vector<uint8_t> decoded = base58_decode(address);
        
        // حذف نسخه و checksum
        return std::vector<uint8_t>(decoded.begin() + 1, decoded.end() - 4);
    }
    
    // تبدیل hash160 به آدرس
    std::string hash160_to_address(const std::vector<uint8_t>& hash160, uint8_t version) {
        if (hash160.size() != 20) {
            throw std::invalid_argument("Hash160 must be 20 bytes");
        }
        
        std::vector<uint8_t> versioned_hash;
        versioned_hash.push_back(version);
        versioned_hash.insert(versioned_hash.end(), hash160.begin(), hash160.end());
        
        std::vector<uint8_t> checksum = calculate_checksum(versioned_hash);
        versioned_hash.insert(versioned_hash.end(), checksum.begin(), checksum.end());
        
        return base58_encode(versioned_hash);
    }
    
    // متدهای کمکی برای محاسبات هش - حالا عمومی هستند
    std::vector<uint8_t> sha256(const std::vector<uint8_t>& data) {
        std::vector<uint8_t> hash(SHA256_DIGEST_LENGTH);
        SHA256(data.data(), data.size(), hash.data());
        return hash;
    }
    
    std::vector<uint8_t> ripemd160(const std::vector<uint8_t>& data) {
        std::vector<uint8_t> hash(RIPEMD160_DIGEST_LENGTH);
        RIPEMD160(data.data(), data.size(), hash.data());
        return hash;
    }
    
    std::vector<uint8_t> hash160(const std::vector<uint8_t>& data) {
        std::vector<uint8_t> sha_hash = sha256(data);
        return ripemd160(sha_hash);
    }
    
    // متد داخلی برای Base58 encoding - حالا عمومی است
    std::string base58_encode(const std::vector<uint8_t>& data) {
        const char* alphabet = "123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz";
        
        // تبدیل به عدد بزرگ
        std::vector<uint8_t> input = data;
        std::vector<uint8_t> output;
        
        // شمارش صفرهای ابتدایی
        size_t leading_zeros = 0;
        while (leading_zeros < input.size() && input[leading_zeros] == 0) {
            leading_zeros++;
        }
        
        // تبدیل به base58
        while (input.size() > 0) {
            uint32_t remainder = 0;
            std::vector<uint8_t> quotient;
            
            for (uint8_t byte : input) {
                remainder = (remainder << 8) + byte;
                if (remainder < 58) {
                    if (!quotient.empty() || remainder != 0) {
                        quotient.push_back(0);
                    }
                } else {
                    uint8_t div = remainder / 58;
                    remainder = remainder % 58;
                    if (!quotient.empty() || div != 0) {
                        quotient.push_back(div);
                    }
                }
            }
            
            output.push_back(alphabet[remainder]);
            input = quotient;
        }
        
        // اضافه کردن '1' برای هر صفر ابتدایی
        std::string result(leading_zeros, '1');
        
        // معکوس کردن خروجی
        for (auto it = output.rbegin(); it != output.rend(); ++it) {
            result += *it;
        }
        
        return result;
    }
    
    // Base58 decoding - حالا عمومی است
    std::vector<uint8_t> base58_decode(const std::string& data) {
        const char* alphabet = "123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz";
        
        // ایجاد جدول تبدیل
        int8_t reverse_alphabet[256];
        std::fill_n(reverse_alphabet, 256, -1);
        for (int i = 0; i < 58; i++) {
            reverse_alphabet[static_cast<uint8_t>(alphabet[i])] = i;
        }
        
        // شمارش '1'های ابتدایی
        size_t leading_ones = 0;
        while (leading_ones < data.size() && data[leading_ones] == '1') {
            leading_ones++;
        }
        
        // تبدیل به بایت
        std::vector<uint8_t> result;
        result.reserve(data.size() * 733 / 1000 + 1); // log(58)/log(256) ~ 0.733
        
        for (size_t i = leading_ones; i < data.size(); i++) {
            char c = data[i];
            if (reverse_alphabet[static_cast<uint8_t>(c)] == -1) {
                throw std::invalid_argument("Invalid Base58 character");
            }
            
            uint32_t carry = reverse_alphabet[static_cast<uint8_t>(c)];
            for (size_t j = 0; j < result.size(); j++) {
                carry += result[j] * 58;
                result[j] = carry & 0xFF;
                carry >>= 8;
            }
            
            while (carry > 0) {
                result.push_back(carry & 0xFF);
                carry >>= 8;
            }
        }
        
        // اضافه کردن صفرهای ابتدایی
        result.insert(result.begin(), leading_ones, 0x00);
        
        return result;
    }
    
    // محاسبه checksum - حالا عمومی است
    std::vector<uint8_t> calculate_checksum(const std::vector<uint8_t>& data) {
        std::vector<uint8_t> hash1 = sha256(data);
        std::vector<uint8_t> hash2 = sha256(hash1);
        
        // 4 بایت اول به عنوان checksum
        return std::vector<uint8_t>(hash2.begin(), hash2.begin() + 4);
    }
};

// پیاده‌سازی متدهای عمومی AddressFactory
AddressFactory::AddressFactory() 
    : impl(std::make_unique<Impl>()) {
    Logger::info("AddressFactory initialized");
}

AddressFactory::~AddressFactory() = default;

std::string AddressFactory::generate_address(const std::vector<uint8_t>& public_key) {
    return impl->generate_p2pkh_address(public_key);
}

std::string AddressFactory::generate_p2pkh_address(const std::vector<uint8_t>& public_key) {
    return impl->generate_p2pkh_address(public_key);
}

std::string AddressFactory::generate_p2sh_address(const std::vector<uint8_t>& script_hash) {
    return impl->generate_p2sh_address(script_hash);
}

std::string AddressFactory::generate_bech32_address(const std::vector<uint8_t>& witness_program) {
    return impl->generate_bech32_address(witness_program);
}

bool AddressFactory::validate_address(const std::string& address) {
    return impl->validate_address(address);
}

bool AddressFactory::validate_p2pkh_address(const std::string& address) {
    try {
        std::vector<uint8_t> decoded = impl->address_to_hash160(address);
        return decoded.size() == 20;
    } catch (...) {
        return false;
    }
}

std::vector<uint8_t> AddressFactory::address_to_hash160(const std::string& address) {
    return impl->address_to_hash160(address);
}

std::string AddressFactory::hash160_to_address(const std::vector<uint8_t>& hash160, uint8_t version) {
    return impl->hash160_to_address(hash160, version);
}

// متدهای داخلی
std::vector<uint8_t> AddressFactory::sha256(const std::vector<uint8_t>& data) {
    return impl->sha256(data);
}

std::vector<uint8_t> AddressFactory::ripemd160(const std::vector<uint8_t>& data) {
    return impl->ripemd160(data);
}

std::vector<uint8_t> AddressFactory::hash160(const std::vector<uint8_t>& data) {
    return impl->hash160(data);
}

std::string AddressFactory::base58_encode(const std::vector<uint8_t>& data) {
    return impl->base58_encode(data);
}

std::vector<uint8_t> AddressFactory::base58_decode(const std::string& data) {
    return impl->base58_decode(data);
}

std::vector<uint8_t> AddressFactory::calculate_checksum(const std::vector<uint8_t>& data) {
    return impl->calculate_checksum(data);
}

} // namespace bitcoin_miner