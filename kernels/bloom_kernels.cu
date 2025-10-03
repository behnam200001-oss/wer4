#include "bloom_kernels.h"
#include "../utils/cuda_utils.h"
#include "../utils/logger.h"
#include <cstdint>

namespace bitcoin_miner {

// Kernel to calculate Bloom filter saturation
__global__ void calculate_bloom_saturation(
    const uint32_t* bloom_filter,
    uint32_t bloom_size,
    float* saturation_result,
    uint32_t* total_bits_set_result
) {
    extern __shared__ uint32_t shared_data[];
    
    uint32_t tid = threadIdx.x + blockIdx.x * blockDim.x;
    uint32_t total_threads = gridDim.x * blockDim.x;
    
    // Initialize shared memory for reduction
    shared_data[threadIdx.x] = 0;
    __syncthreads();
    
    // Each thread processes multiple elements
    uint32_t count = 0;
    for (uint32_t i = tid; i < bloom_size; i += total_threads) {
        count += __popc(bloom_filter[i]);
    }
    
    // Store in shared memory
    shared_data[threadIdx.x] = count;
    __syncthreads();
    
    // Reduce in shared memory
    for (uint32_t s = blockDim.x / 2; s > 0; s >>= 1) {
        if (threadIdx.x < s) {
            shared_data[threadIdx.x] += shared_data[threadIdx.x + s];
        }
        __syncthreads();
    }
    
    // Write block result to global memory
    if (threadIdx.x == 0) {
        total_bits_set_result[blockIdx.x] = shared_data[0];
    }
}

// Kernel to finalize saturation calculation
__global__ void finalize_saturation(
    const uint32_t* block_sums,
    uint32_t num_blocks,
    uint32_t total_bits,
    float* saturation_result
) {
    uint32_t tid = threadIdx.x;
    
    extern __shared__ uint32_t shared_data[];
    shared_data[tid] = 0;
    __syncthreads();
    
    // Load block sums into shared memory
    if (tid < num_blocks) {
        shared_data[tid] = block_sums[tid];
    }
    __syncthreads();
    
    // Reduce in shared memory
    for (uint32_t s = blockDim.x / 2; s > 0; s >>= 1) {
        if (tid < s) {
            shared_data[tid] += shared_data[tid + s];
        }
        __syncthreads();
    }
    
    // Calculate saturation
    if (tid == 0) {
        uint32_t total_bits_set = shared_data[0];
        *saturation_result = (float)total_bits_set / total_bits;
    }
}

// Function to calculate Bloom filter saturation from host
float calculate_bloom_saturation_host(const uint32_t* d_bloom_filter, uint32_t bloom_size, cudaStream_t stream) {
    const uint32_t threads_per_block = 256;
    const uint32_t blocks_per_grid = (bloom_size + threads_per_block - 1) / threads_per_block;
    
    // Allocate device memory for intermediate results
    uint32_t* d_block_sums;
    float* d_saturation;
    CUDA_CHECK(cudaMalloc(&d_block_sums, blocks_per_grid * sizeof(uint32_t)));
    CUDA_CHECK(cudaMalloc(&d_saturation, sizeof(float)));
    
    // Launch kernel to calculate block sums
    calculate_bloom_saturation<<<blocks_per_grid, threads_per_block, threads_per_block * sizeof(uint32_t), stream>>>(
        d_bloom_filter, bloom_size, d_saturation, d_block_sums
    );
    
    // Launch kernel to finalize saturation calculation
    finalize_saturation<<<1, min(blocks_per_grid, 1024U), min(blocks_per_grid, 1024U) * sizeof(uint32_t), stream>>>(
        d_block_sums, blocks_per_grid, bloom_size * 32, d_saturation
    );
    
    // Copy result back to host
    float saturation;
    CUDA_CHECK(cudaMemcpyAsync(&saturation, d_saturation, sizeof(float), cudaMemcpyDeviceToHost, stream));
    
    // Free device memory
    CUDA_CHECK(cudaFree(d_block_sums));
    CUDA_CHECK(cudaFree(d_saturation));
    
    return saturation;
}

// Original kernel with the error - now fixed
__global__ void bloom_kernel_fixed(
    const uint32_t* bloom_filter,
    uint32_t bloom_size,
    // ... other parameters ...
) {
    // Calculate thread and block indices
    uint32_t tid = threadIdx.x + blockIdx.x * blockDim.x;
    uint32_t total_threads = gridDim.x * blockDim.x;
    
    // Calculate total bits in the Bloom filter
    const uint32_t bits_in_word = 32;  // 32 bits per word
    const uint32_t total_bits = bloom_size * bits_in_word;
    
    // Calculate total bits set (using shared memory for efficiency)
    extern __shared__ uint32_t shared_bits[];
    shared_bits[threadIdx.x] = 0;
    __syncthreads();
    
    // Each thread counts bits in its assigned portion
    uint32_t local_count = 0;
    for (uint32_t i = tid; i < bloom_size; i += total_threads) {
        local_count += __popc(bloom_filter[i]);
    }
    
    // Store in shared memory
    shared_bits[threadIdx.x] = local_count;
    __syncthreads();
    
    // Reduce within block
    for (uint32_t s = blockDim.x / 2; s > 0; s >>= 1) {
        if (threadIdx.x < s) {
            shared_bits[threadIdx.x] += shared_bits[threadIdx.x + s];
        }
        __syncthreads();
    }
    
    // First thread in block writes to global memory
    __shared__ uint32_t block_total;
    if (threadIdx.x == 0) {
        block_total = shared_bits[0];
    }
    __syncthreads();
    
    // Now we have the total bits set for this block
    uint32_t total_bits_set = block_total;
    
    // Original code that was causing the error - now fixed
    float saturation = (float)total_bits_set / total_bits;
    float bits_per_word = (float)total_bits_set / bits_in_word;
    
    // Continue with the rest of the kernel...
    // ... existing code ...
}

// Additional helper kernels for Bloom filter operations
__global__ void bloom_insert_kernel(
    uint32_t* bloom_filter,
    uint32_t bloom_size,
    const uint8_t* keys,
    uint32_t key_count,
    uint32_t hash_seed
) {
    uint32_t tid = blockIdx.x * blockDim.x + threadIdx.x;
    if (tid >= key_count) return;
    
    const uint8_t* key = keys + tid * 32;  // Assuming 32-byte keys
    
    // Simple hash function (in practice, use multiple hash functions)
    uint32_t hash = 0;
    for (uint32_t i = 0; i < 32; i++) {
        hash = (hash * 31 + key[i]) ^ hash_seed;
    }
    
    // Set bit in Bloom filter
    uint32_t bit_index = hash % (bloom_size * 32);
    uint32_t word_index = bit_index / 32;
    uint32_t bit_offset = bit_index % 32;
    
    atomicOr(&bloom_filter[word_index], 1 << bit_offset);
}

__global__ void bloom_check_kernel(
    const uint32_t* bloom_filter,
    uint32_t bloom_size,
    const uint8_t* keys,
    uint32_t key_count,
    uint32_t hash_seed,
    bool* results
) {
    uint32_t tid = blockIdx.x * blockDim.x + threadIdx.x;
    if (tid >= key_count) return;
    
    const uint8_t* key = keys + tid * 32;  // Assuming 32-byte keys
    
    // Simple hash function (in practice, use multiple hash functions)
    uint32_t hash = 0;
    for (uint32_t i = 0; i < 32; i++) {
        hash = (hash * 31 + key[i]) ^ hash_seed;
    }
    
    // Check bit in Bloom filter
    uint32_t bit_index = hash % (bloom_size * 32);
    uint32_t word_index = bit_index / 32;
    uint32_t bit_offset = bit_index % 32;
    
    results[tid] = (bloom_filter[word_index] & (1 << bit_offset)) != 0;
}

} // namespace bitcoin_miner