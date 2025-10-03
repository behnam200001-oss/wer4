#include "bloom_kernels.h"
#include "../utils/cuda_utils.h"
#include "../utils/logger.h"
#include <cstdint>

namespace bitcoin_miner {

// Kernel to calculate Bloom filter saturation
__global__ void calculate_bloom_saturation_kernel(
    const uint64_t* bloom_filter,
    uint64_t bloom_size,
    uint64_t* total_bits_set_result
) {
    extern __shared__ uint64_t shared_data[];
    
    uint32_t tid = threadIdx.x + blockIdx.x * blockDim.x;
    uint32_t total_threads = gridDim.x * blockDim.x;
    
    // Initialize shared memory for reduction
    if (threadIdx.x < blockDim.x) {
        shared_data[threadIdx.x] = 0;
    }
    __syncthreads();
    
    // Each thread processes multiple elements
    uint64_t count = 0;
    for (uint64_t i = tid; i < bloom_size; i += total_threads) {
        if (i < bloom_size) {
            count += __popcll(bloom_filter[i]);
        }
    }
    
    // Store in shared memory
    if (threadIdx.x < blockDim.x) {
        shared_data[threadIdx.x] = count;
    }
    __syncthreads();
    
    // Reduce in shared memory
    for (uint32_t s = blockDim.x / 2; s > 0; s >>= 1) {
        if (threadIdx.x < s && threadIdx.x + s < blockDim.x) {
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
__global__ void finalize_saturation_kernel(
    const uint64_t* block_sums,
    uint32_t num_blocks,
    uint64_t total_bits,
    float* saturation_result
) {
    uint32_t tid = threadIdx.x;
    
    extern __shared__ uint64_t shared_data[];
    
    // Initialize shared memory
    if (tid < blockDim.x) {
        shared_data[tid] = 0;
    }
    __syncthreads();
    
    // Load block sums into shared memory
    if (tid < num_blocks) {
        shared_data[tid] = block_sums[tid];
    }
    __syncthreads();
    
    // Reduce in shared memory
    for (uint32_t s = blockDim.x / 2; s > 0; s >>= 1) {
        if (tid < s && tid + s < blockDim.x) {
            shared_data[tid] += shared_data[tid + s];
        }
        __syncthreads();
    }
    
    // Calculate saturation
    if (tid == 0) {
        uint64_t total_bits_set = shared_data[0];
        if (total_bits > 0) {
            *saturation_result = (float)total_bits_set / total_bits;
        } else {
            *saturation_result = 0.0f;
        }
    }
}

// Function to calculate Bloom filter saturation from host
float calculate_bloom_saturation_host(const uint64_t* d_bloom_filter, uint64_t bloom_size, cudaStream_t stream) {
    if (bloom_size == 0 || d_bloom_filter == nullptr) {
        return 0.0f;
    }
    
    const uint32_t threads_per_block = 256;
    const uint32_t blocks_per_grid = (bloom_size + threads_per_block - 1) / threads_per_block;
    const uint32_t actual_blocks = min(blocks_per_grid, 65535u);
    
    // Allocate device memory for intermediate results
    uint64_t* d_block_sums = nullptr;
    float* d_saturation = nullptr;
    
    CUDA_CHECK(cudaMalloc(&d_block_sums, actual_blocks * sizeof(uint64_t)));
    CUDA_CHECK(cudaMalloc(&d_saturation, sizeof(float)));
    
    // Initialize memory
    CUDA_CHECK(cudaMemset(d_block_sums, 0, actual_blocks * sizeof(uint64_t)));
    CUDA_CHECK(cudaMemset(d_saturation, 0, sizeof(float)));
    
    // Launch kernel to calculate block sums
    calculate_bloom_saturation_kernel<<<actual_blocks, threads_per_block, threads_per_block * sizeof(uint64_t), stream>>>(
        d_bloom_filter, bloom_size, d_block_sums
    );
    CUDA_CHECK(cudaGetLastError());
    
    // Launch kernel to finalize saturation calculation
    uint32_t finalize_threads = min(actual_blocks, 1024u);
    finalize_saturation_kernel<<<1, finalize_threads, finalize_threads * sizeof(uint64_t), stream>>>(
        d_block_sums, actual_blocks, bloom_size * 64, d_saturation
    );
    CUDA_CHECK(cudaGetLastError());
    
    // Copy result back to host
    float saturation = 0.0f;
    CUDA_CHECK(cudaMemcpyAsync(&saturation, d_saturation, sizeof(float), cudaMemcpyDeviceToHost, stream));
    
    // Synchronize stream to ensure completion
    CUDA_CHECK(cudaStreamSynchronize(stream));
    
    // Free device memory
    CUDA_CHECK(cudaFree(d_block_sums));
    CUDA_CHECK(cudaFree(d_saturation));
    
    return saturation;
}

// Kernel for fixed Bloom filter check
__global__ void bloom_kernel_fixed(
    const uint64_t* bloom_filter,
    uint64_t bloom_size,
    const uint8_t* keys,
    uint32_t key_count,
    bool* results
) {
    uint32_t tid = threadIdx.x + blockIdx.x * blockDim.x;
    
    if (tid < key_count) {
        const uint8_t* key = keys + tid * 32;
        
        uint64_t hash = 0;
        for (uint32_t i = 0; i < 32; i++) {
            hash = (hash * 31 + key[i]);
        }
        hash = hash % (bloom_size * 64);
        
        uint64_t word_index = hash / 64;
        uint64_t bit_offset = hash % 64;
        
        results[tid] = (word_index < bloom_size) ? 
                       (bloom_filter[word_index] & (1ULL << bit_offset)) != 0 : false;
    }
}

// Kernel for Bloom filter insertion
__global__ void bloom_insert_kernel(
    uint64_t* bloom_filter,
    uint64_t bloom_size,
    const uint8_t* keys,
    uint32_t key_count,
    uint64_t hash_seed
) {
    uint32_t tid = blockIdx.x * blockDim.x + threadIdx.x;
    if (tid >= key_count) return;
    
    const uint8_t* key = keys + tid * 32;
    
    uint64_t hash = 0;
    for (uint32_t i = 0; i < 32; i++) {
        hash = (hash * 31 + key[i]) ^ hash_seed;
    }
    hash = hash % (bloom_size * 64);
    
    uint64_t word_index = hash / 64;
    uint64_t bit_offset = hash % 64;
    
    if (word_index < bloom_size) {
        atomicOr((unsigned long long*)&bloom_filter[word_index], (1ULL << bit_offset));
    }
}

// Kernel for Bloom filter check
__global__ void bloom_check_kernel(
    const uint64_t* bloom_filter,
    uint64_t bloom_size,
    const uint8_t* keys,
    uint32_t key_count,
    uint64_t hash_seed,
    bool* results
) {
    uint32_t tid = blockIdx.x * blockDim.x + threadIdx.x;
    if (tid >= key_count) return;
    
    const uint8_t* key = keys + tid * 32;
    
    uint64_t hash = 0;
    for (uint32_t i = 0; i < 32; i++) {
        hash = (hash * 31 + key[i]) ^ hash_seed;
    }
    hash = hash % (bloom_size * 64);
    
    uint64_t word_index = hash / 64;
    uint64_t bit_offset = hash % 64;
    
    results[tid] = (word_index < bloom_size) ? 
                   (bloom_filter[word_index] & (1ULL << bit_offset)) != 0 : false;
}

// Kernel for multi-hash Bloom filter check
__global__ void bloom_check_multihash_kernel(
    const uint64_t* bloom_filter,
    uint64_t bloom_size,
    const uint8_t* keys,
    uint32_t key_count,
    uint32_t num_hashes,
    uint64_t seed,
    bool* results
) {
    uint32_t tid = blockIdx.x * blockDim.x + threadIdx.x;
    if (tid >= key_count) return;
    
    const uint8_t* key = keys + tid * 32;
    bool found = true;
    
    for (uint32_t i = 0; i < num_hashes && found; i++) {
        uint64_t current_seed = seed ^ (i * 0x123456789ABCDEFULL);
        
        uint64_t hash = 0;
        for (uint32_t j = 0; j < 32; j++) {
            hash = (hash * 31 + key[j]) ^ current_seed;
        }
        hash = hash % (bloom_size * 64);
        
        uint64_t word_index = hash / 64;
        uint64_t bit_offset = hash % 64;
        
        if (word_index >= bloom_size || (bloom_filter[word_index] & (1ULL << bit_offset)) == 0) {
            found = false;
        }
    }
    
    results[tid] = found;
}

// Kernel for multi-hash Bloom filter insertion
__global__ void bloom_insert_multihash_kernel(
    uint64_t* bloom_filter,
    uint64_t bloom_size,
    const uint8_t* keys,
    uint32_t key_count,
    uint32_t num_hashes,
    uint64_t seed
) {
    uint32_t tid = blockIdx.x * blockDim.x + threadIdx.x;
    if (tid >= key_count) return;
    
    const uint8_t* key = keys + tid * 32;
    
    for (uint32_t i = 0; i < num_hashes; i++) {
        uint64_t current_seed = seed ^ (i * 0x123456789ABCDEFULL);
        
        uint64_t hash = 0;
        for (uint32_t j = 0; j < 32; j++) {
            hash = (hash * 31 + key[j]) ^ current_seed;
        }
        hash = hash % (bloom_size * 64);
        
        uint64_t word_index = hash / 64;
        uint64_t bit_offset = hash % 64;
        
        if (word_index < bloom_size) {
            atomicOr((unsigned long long*)&bloom_filter[word_index], (1ULL << bit_offset));
        }
    }
}

// Host function for bloom_kernel_fixed
void bloom_check_host(const uint64_t* d_bloom_filter, uint64_t bloom_size, const uint8_t* d_keys, uint32_t key_count, bool* d_results, cudaStream_t stream) {
    if (!d_bloom_filter || !d_keys || !d_results || bloom_size == 0 || key_count == 0) return;
    
    const uint32_t threads_per_block = 256;
    const uint32_t blocks_per_grid = (key_count + threads_per_block - 1) / threads_per_block;
    
    bloom_kernel_fixed<<<blocks_per_grid, threads_per_block, 0, stream>>>(
        d_bloom_filter, bloom_size, d_keys, key_count, d_results
    );
    CUDA_CHECK(cudaGetLastError());
    CUDA_CHECK(cudaStreamSynchronize(stream));
}

// Host function for bloom_insert_kernel
void bloom_insert_host(uint64_t* d_bloom_filter, uint64_t bloom_size, const uint8_t* d_keys, uint32_t key_count, uint64_t hash_seed, cudaStream_t stream) {
    if (!d_bloom_filter || !d_keys || bloom_size == 0 || key_count == 0) return;
    
    const uint32_t threads_per_block = 256;
    const uint32_t blocks_per_grid = (key_count + threads_per_block - 1) / threads_per_block;
    
    bloom_insert_kernel<<<blocks_per_grid, threads_per_block, 0, stream>>>(
        d_bloom_filter, bloom_size, d_keys, key_count, hash_seed
    );
    CUDA_CHECK(cudaGetLastError());
    CUDA_CHECK(cudaStreamSynchronize(stream));
}

// Host function for bloom_check_kernel
void bloom_check_single_hash_host(const uint64_t* d_bloom_filter, uint64_t bloom_size, const uint8_t* d_keys, uint32_t key_count, uint64_t hash_seed, bool* d_results, cudaStream_t stream) {
    if (!d_bloom_filter || !d_keys || !d_results || bloom_size == 0 || key_count == 0) return;
    
    const uint32_t threads_per_block = 256;
    const uint32_t blocks_per_grid = (key_count + threads_per_block - 1) / threads_per_block;
    
    bloom_check_kernel<<<blocks_per_grid, threads_per_block, 0, stream>>>(
        d_bloom_filter, bloom_size, d_keys, key_count, hash_seed, d_results
    );
    CUDA_CHECK(cudaGetLastError());
    CUDA_CHECK(cudaStreamSynchronize(stream));
}

// Host function for bloom_check_multihash_kernel
void bloom_check_multihash_host(const uint64_t* d_bloom_filter, uint64_t bloom_size, const uint8_t* d_keys, uint32_t key_count, uint32_t num_hashes, uint64_t seed, bool* d_results, cudaStream_t stream) {
    if (!d_bloom_filter || !d_keys || !d_results || bloom_size == 0 || key_count == 0 || num_hashes == 0) return;
    
    const uint32_t threads_per_block = 256;
    const uint32_t blocks_per_grid = (key_count + threads_per_block - 1) / threads_per_block;
    
    bloom_check_multihash_kernel<<<blocks_per_grid, threads_per_block, 0, stream>>>(
        d_bloom_filter, bloom_size, d_keys, key_count, num_hashes, seed, d_results
    );
    CUDA_CHECK(cudaGetLastError());
    CUDA_CHECK(cudaStreamSynchronize(stream));
}

// Host function for bloom_insert_multihash_kernel
void bloom_insert_multihash_host(uint64_t* d_bloom_filter, uint64_t bloom_size, const uint8_t* d_keys, uint32_t key_count, uint32_t num_hashes, uint64_t seed, cudaStream_t stream) {
    if (!d_bloom_filter || !d_keys || bloom_size == 0 || key_count == 0 || num_hashes == 0) return;
    
    const uint32_t threads_per_block = 256;
    const uint32_t blocks_per_grid = (key_count + threads_per_block - 1) / threads_per_block;
    
    bloom_insert_multihash_kernel<<<blocks_per_grid, threads_per_block, 0, stream>>>(
        d_bloom_filter, bloom_size, d_keys, key_count, num_hashes, seed
    );
    CUDA_CHECK(cudaGetLastError());
    CUDA_CHECK(cudaStreamSynchronize(stream));
}

} // namespace bitcoin_miner
