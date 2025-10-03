#include "secp256k1_wrapper.h"
#include "../utils/logger.h"
#include <stdexcept>

namespace bitcoin_miner {

Secp256k1Wrapper::Secp256k1Wrapper() : ctx_(nullptr) {
    if (!initialize_context()) {
        throw std::runtime_error("Failed to initialize secp256k1 context");
    }
}

Secp256k1Wrapper::~Secp256k1Wrapper() {
    cleanup_context();
}

bool Secp256k1Wrapper::initialize_context() {
    ctx_ = secp256k1_context_create(
        SECP256K1_CONTEXT_SIGN | SECP256K1_CONTEXT_VERIFY | SECP256K1_CONTEXT_DECLASSIFY
    );
    
    if (!ctx_) {
        Logger::error("Failed to create secp256k1 context");
        return false;
    }
    
    // تصادفی‌سازی context
    std::vector<uint8_t> seed(32);
    // در اینجا باید از منبع تصادفی امن استفاده کنید
    // برای مثال از SecureRandom
    
    if (!secp256k1_context_randomize(ctx_, seed.data())) {
        Logger::error("Failed to randomize secp256k1 context");
        cleanup_context();
        return false;
    }
    
    Logger::info("secp256k1 context initialized successfully");
    return true;
}

void Secp256k1Wrapper::cleanup_context() {
    if (ctx_) {
        secp256k1_context_destroy(ctx_);
        ctx_ = nullptr;
    }
}

std::vector<uint8_t> Secp256k1Wrapper::generate_public_key(
    const std::vector<uint8_t>& private_key, 
    bool compressed) {
    
    if (!validate_private_key(private_key)) {
        throw std::invalid_argument("Invalid private key");
    }
    
    secp256k1_pubkey pubkey;
    if (!secp256k1_ec_pubkey_create(ctx_, &pubkey, private_key.data())) {
        throw std::runtime_error("Failed to create public key");
    }
    
    std::vector<uint8_t> result(compressed ? 33 : 65);
    size_t output_len = result.size();
    
    if (!secp256k1_ec_pubkey_serialize(
            ctx_, result.data(), &output_len, &pubkey,
            compressed ? SECP256K1_EC_COMPRESSED : SECP256K1_EC_UNCOMPRESSED)) {
        throw std::runtime_error("Failed to serialize public key");
    }
    
    result.resize(output_len);
    return result;
}

std::vector<std::vector<uint8_t>> Secp256k1Wrapper::generate_public_keys(
    const std::vector<std::vector<uint8_t>>& private_keys, 
    bool compressed) {
    
    std::vector<std::vector<uint8_t>> results;
    results.reserve(private_keys.size());
    
    for (const auto& private_key : private_keys) {
        try {
            auto public_key = generate_public_key(private_key, compressed);
            results.push_back(std::move(public_key));
        } catch (const std::exception& e) {
            Logger::warning("Failed to generate public key: {}", e.what());
            // می‌توانید یک کلید عمومی خالی اضافه کنید یا از این کلید صرف نظر کنید
        }
    }
    
    return results;
}

bool Secp256k1Wrapper::validate_private_key(const std::vector<uint8_t>& private_key) {
    if (private_key.size() != 32) {
        return false;
    }
    
    return secp256k1_ec_seckey_verify(ctx_, private_key.data()) == 1;
}

bool Secp256k1Wrapper::verify_signature(
    const std::vector<uint8_t>& message,
    const std::vector<uint8_t>& signature,
    const std::vector<uint8_t>& public_key) {
    
    secp256k1_pubkey pubkey;
    if (!secp256k1_ec_pubkey_parse(ctx_, &pubkey, public_key.data(), public_key.size())) {
        return false;
    }
    
    secp256k1_ecdsa_signature sig;
    if (!secp256k1_ecdsa_signature_parse_der(ctx_, &sig, signature.data(), signature.size())) {
        return false;
    }
    
    // نرمال‌سازی امضا
    if (!secp256k1_ecdsa_signature_normalize(ctx_, &sig, &sig)) {
        return false;
    }
    
    return secp256k1_ecdsa_verify(ctx_, &sig, message.data(), &pubkey) == 1;
}

bool Secp256k1Wrapper::recover_public_key(
    const std::vector<uint8_t>& message,
    const std::vector<uint8_t>& signature,
    int recovery_id,
    std::vector<uint8_t>& public_key) {
    
    secp256k1_ecdsa_recoverable_signature sig;
    if (!secp256k1_ecdsa_recoverable_signature_parse_compact(
            ctx_, &sig, signature.data(), recovery_id)) {
        return false;
    }
    
    secp256k1_pubkey pubkey;
    if (!secp256k1_ecdsa_recover(ctx_, &pubkey, &sig, message.data())) {
        return false;
    }
    
    public_key.resize(65);
    size_t output_len = public_key.size();
    
    if (!secp256k1_ec_pubkey_serialize(
            ctx_, public_key.data(), &output_len, &pubkey, SECP256K1_EC_UNCOMPRESSED)) {
        return false;
    }
    
    public_key.resize(output_len);
    return true;
}

} // namespace bitcoin_miner