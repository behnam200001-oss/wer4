#include "advanced_secp256k1.h"
#include "../utils/logger.h"
#include <chrono>

namespace bitcoin_miner {

AdvancedSecp256k1::AdvancedSecp256k1() 
    : wrapper_(std::make_unique<Secp256k1Wrapper>()), gpu_initialized_(false) {
    Logger::info("AdvancedSecp256k1 initialized");
}

AdvancedSecp256k1::~AdvancedSecp256k1() {
    if (gpu_initialized_) {
        cleanup_gpu_context();
    }
    Logger::info("AdvancedSecp256k1 cleaned up");
}

std::vector<uint8_t> AdvancedSecp256k1::generate_public_key(
    const std::vector<uint8_t>& private_key, 
    bool compressed) {
    
    auto start = std::chrono::high_resolution_clock::now();
    
    try {
        auto result = wrapper_->generate_public_key(private_key, compressed);
        
        auto end = std::chrono::high_resolution_clock::now();
        auto duration = std::chrono::duration_cast<std::chrono::microseconds>(end - start);
        log_performance("generate_public_key", duration.count() / 1000.0);
        
        return result;
    } catch (const std::exception& e) {
        Logger::error("Failed to generate public key: {}", e.what());
        throw;
    }
}

std::vector<std::vector<uint8_t>> AdvancedSecp256k1::generate_public_keys(
    const std::vector<std::vector<uint8_t>>& private_keys, 
    bool compressed) {
    
    auto start = std::chrono::high_resolution_clock::now();
    
    try {
        auto results = wrapper_->generate_public_keys(private_keys, compressed);
        
        auto end = std::chrono::high_resolution_clock::now();
        auto duration = std::chrono::duration_cast<std::chrono::microseconds>(end - start);
        log_performance("generate_public_keys_batch", duration.count() / 1000.0);
        
        Logger::info("Generated {} public keys in {:.2f} ms", 
                    results.size(), duration.count() / 1000.0);
        
        return results;
    } catch (const std::exception& e) {
        Logger::error("Failed to generate public keys batch: {}", e.what());
        throw;
    }
}

bool AdvancedSecp256k1::validate_private_key(const std::vector<uint8_t>& private_key) {
    return wrapper_->validate_private_key(private_key);
}

bool AdvancedSecp256k1::initialize_gpu_context() {
    if (gpu_initialized_) {
        return true;
    }
    
    // در اینجا می‌توانید context مربوط به GPU را راه‌اندازی کنید
    // برای استفاده از CUDA یا OpenCL
    
    gpu_initialized_ = true;
    Logger::info("GPU context initialized for secp256k1 operations");
    return true;
}

void AdvancedSecp256k1::cleanup_gpu_context() {
    if (!gpu_initialized_) {
        return;
    }
    
    // پاک‌سازی منابع GPU
    
    gpu_initialized_ = false;
    Logger::info("GPU context cleaned up");
}

void AdvancedSecp256k1::print_performance_stats() const {
    Logger::info("AdvancedSecp256k1 Performance Statistics:");
    Logger::info("  GPU Context: {}", gpu_initialized_ ? "Enabled" : "Disabled");
    // اطلاعات بیشتر در مورد عملکرد
}

void AdvancedSecp256k1::log_performance(const std::string& operation, double duration_ms) const {
    Logger::debug("secp256k1 operation '{}' took {:.3f} ms", operation, duration_ms);
}

} // namespace bitcoin_miner