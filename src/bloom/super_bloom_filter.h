#pragma once
#ifndef SUPER_BLOOM_FILTER_H
#define SUPER_BLOOM_FILTER_H

#include <string>
#include <vector>
#include <cstdint>
#include <memory>
#include <atomic>
#include <mutex>
#include <cuda_runtime.h>

namespace bitcoin_miner {

// ساختار برای نمایش GPU
struct GPU_BloomFilter {
    uint64_t* data;
    size_t bit_size;
    uint32_t num_hashes;
    uint64_t seed;
    size_t array_size;
};

class SuperBloomFilter {
public:
    SuperBloomFilter(size_t expected_elements, double false_positive_rate, uint64_t seed = 1234567890);
    ~SuperBloomFilter();

    bool initialize();
    void cleanup();

    void add_address(const std::string& address);
    void add_address_batch(const std::vector<std::string>& addresses);
    bool contains(const std::string& address) const;
    std::vector<bool> contains_batch(const std::vector<std::string>& addresses) const;

    void update_gpu_representation();
    GPU_BloomFilter get_gpu_representation() const;

    double get_false_positive_rate() const;
    double get_saturation() const;
    size_t get_byte_size() const;

    bool load_from_file(const std::string& filename);
    bool save_to_file(const std::string& filename) const;

    bool validate() const;

    // متدهای جدید برای دسترسی به پارامترها
    size_t get_bit_size() const { return bit_size; }
    uint32_t get_num_hashes() const { return num_hashes; }
    size_t get_element_count() const { return element_count.load(); }

private:
    void calculate_optimal_parameters();
    size_t calculate_optimal_bit_size(size_t n, double p);
    uint32_t calculate_optimal_num_hashes(size_t n, size_t m);

    uint64_t murmurhash3_64(const void* key, size_t len, uint64_t seed) const;
    uint64_t double_hash(const std::string& data, uint32_t hash_index) const;

    bool initialize_gpu();
    void cleanup_gpu();

    // متغیرهای عضو
    size_t expected_elements;
    double target_false_positive_rate;
    uint64_t seed;
    size_t bit_size;
    uint32_t num_hashes;
    size_t array_size;
    std::vector<uint64_t> bit_array;
    std::atomic<size_t> element_count;
    mutable std::mutex bloom_mutex;

    // موارد مربوط به GPU
    bool gpu_initialized;
    uint64_t* d_bit_array;

    static constexpr uint64_t SEED2 = 0xFEDCBA0987654321ULL;
};

} // namespace bitcoin_miner

#endif // SUPER_BLOOM_FILTER_H