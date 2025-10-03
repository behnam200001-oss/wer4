#pragma once
#ifndef BLOOM_KERNELS_H
#define BLOOM_KERNELS_H

#include <cstdint>
#include <cuda_runtime.h>

namespace bitcoin_miner {

// Kernel declarations
__global__ void calculate_bloom_saturation_kernel(
    const uint64_t* bloom_filter,
    uint64_t bloom_size,
    uint64_t* total_bits_set_result
);

__global__ void finalize_saturation_kernel(
    const uint64_t* block_sums,
    uint32_t num_blocks,
    uint64_t total_bits,
    float* saturation_result
);

// Host functions - بدون stream parameter
float calculate_bloom_saturation_host(const uint64_t* d_bloom_filter, uint64_t bloom_size);

__global__ void bloom_kernel_fixed(
    const uint64_t* bloom_filter,
    uint64_t bloom_size,
    const uint8_t* keys,
    uint32_t key_count,
    bool* results
);

__global__ void bloom_insert_kernel(
    uint64_t* bloom_filter,
    uint64_t bloom_size,
    const uint8_t* keys,
    uint32_t key_count,
    uint64_t hash_seed
);

__global__ void bloom_check_kernel(
    const uint64_t* bloom_filter,
    uint64_t bloom_size,
    const uint8_t* keys,
    uint32_t key_count,
    uint64_t hash_seed,
    bool* results
);

__global__ void bloom_check_multihash_kernel(
    const uint64_t* bloom_filter,
    uint64_t bloom_size,
    const uint8_t* keys,
    uint32_t key_count,
    uint32_t num_hashes,
    uint64_t seed,
    bool* results
);

__global__ void bloom_insert_multihash_kernel(
    uint64_t* bloom_filter,
    uint64_t bloom_size,
    const uint8_t* keys,
    uint32_t key_count,
    uint32_t num_hashes,
    uint64_t seed
);

// Host functions for kernel launches - بدون stream
void bloom_check_host(const uint64_t* d_bloom_filter, uint64_t bloom_size, const uint8_t* d_keys, uint32_t key_count, bool* d_results);
void bloom_insert_host(uint64_t* d_bloom_filter, uint64_t bloom_size, const uint8_t* d_keys, uint32_t key_count, uint64_t hash_seed);
void bloom_check_single_hash_host(const uint64_t* d_bloom_filter, uint64_t bloom_size, const uint8_t* d_keys, uint32_t key_count, uint64_t hash_seed, bool* d_results);
void bloom_check_multihash_host(const uint64_t* d_bloom_filter, uint64_t bloom_size, const uint8_t* d_keys, uint32_t key_count, uint32_t num_hashes, uint64_t seed, bool* d_results);
void bloom_insert_multihash_host(uint64_t* d_bloom_filter, uint64_t bloom_size, const uint8_t* d_keys, uint32_t key_count, uint32_t num_hashes, uint64_t seed);

} // namespace bitcoin_miner

#endif // BLOOM_KERNELS_H