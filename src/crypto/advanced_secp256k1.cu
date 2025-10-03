#include "advanced_secp256k1.h"
#include <cuda_runtime.h>
#include <stdint.h>

namespace bitcoin_miner {

__constant__ uint32_t secp256k1_p[8] = {
    0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF,
    0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFE, 0xFFFFFC2F
};

__constant__ uint32_t secp256k1_n[8] = {
    0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFE,
    0xBAAEDCE6, 0xAF48A03B, 0xBFD25E8C, 0xD0364141
};

__constant__ uint32_t secp256k1_gx[8] = {
    0x79BE667E, 0xF9DCBBAC, 0x55A06295, 0xCE870B07,
    0x029BFCDB, 0x2DCE28D9, 0x59F2815B, 0x16F81798
};

__constant__ uint32_t secp256k1_gy[8] = {
    0x483ADA77, 0x26A3C465, 0x5DA4FBFC, 0x0E1108A8,
    0xFD17B448, 0xA6855419, 0x9C47D08F, 0xFB10D4B8
};

__device__ void fe_add(uint32_t* r, const uint32_t* a, const uint32_t* b) {
    uint64_t carry = 0;
    for (int i = 0; i < 8; i++) {
        carry += (uint64_t)a[i] + b[i];
        r[i] = carry & 0xFFFFFFFF;
        carry >>= 32;
    }
    // Reduce modulo p if needed
    uint32_t tmp[8];
    for (int i = 0; i < 8; i++) tmp[i] = r[i];
    if (carry || fe_cmp(tmp, secp256k1_p) >= 0) {
        carry = 0;
        for (int i = 0; i < 8; i++) {
            carry += (uint64_t)tmp[i] - secp256k1_p[i];
            r[i] = carry & 0xFFFFFFFF;
            carry >>= 32;
        }
    }
}

__device__ void fe_sub(uint32_t* r, const uint32_t* a, const uint32_t* b) {
    uint64_t borrow = 0;
    for (int i = 0; i < 8; i++) {
        borrow += (uint64_t)a[i] - b[i];
        r[i] = borrow & 0xFFFFFFFF;
        borrow >>= 32;
    }
    if (borrow) {
        uint64_t carry = 0;
        for (int i = 0; i < 8; i++) {
            carry += (uint64_t)r[i] + secp256k1_p[i];
            r[i] = carry & 0xFFFFFFFF;
            carry >>= 32;
        }
    }
}

__device__ void fe_mul(uint32_t* r, const uint32_t* a, const uint32_t* b) {
    uint64_t t[16] = {0};
    for (int i = 0; i < 8; i++) {
        uint64_t carry = 0;
        for (int j = 0; j < 8; j++) {
            carry += t[i + j] + (uint64_t)a[i] * b[j];
            t[i + j] = carry & 0xFFFFFFFF;
            carry >>= 32;
        }
        t[i + 8] = carry;
    }
    // Reduce modulo p
    uint32_t tmp[8];
    for (int i = 0; i < 8; i++) tmp[i] = t[i];
    while (fe_cmp(tmp, secp256k1_p) >= 0) {
        uint64_t carry = 0;
        for (int i = 0; i < 8; i++) {
            carry += (uint64_t)tmp[i] - secp256k1_p[i];
            tmp[i] = carry & 0xFFFFFFFF;
            carry >>= 32;
        }
    }
    for (int i = 0; i < 8; i++) r[i] = tmp[i];
}

__device__ void fe_copy(uint32_t* r, const uint32_t* a) {
    for (int i = 0; i < 8; i++) r[i] = a[i];
}

__device__ void fe_set_zero(uint32_t* r) {
    for (int i = 0; i < 8; i++) r[i] = 0;
}

__device__ int fe_cmp(const uint32_t* a, const uint32_t* b) {
    for (int i = 7; i >= 0; i--) {
        if (a[i] > b[i]) return 1;
        if (a[i] < b[i]) return -1;
    }
    return 0;
}

__device__ void fe_to_bytes(uint8_t* bytes, const uint32_t* fe) {
    for (int i = 0; i < 8; i++) {
        bytes[i * 4] = (fe[7 - i] >> 24) & 0xFF;
        bytes[i * 4 + 1] = (fe[7 - i] >> 16) & 0xFF;
        bytes[i * 4 + 2] = (fe[7 - i] >> 8) & 0xFF;
        bytes[i * 4 + 3] = fe[7 - i] & 0xFF;
    }
}

__device__ void bytes_to_scalar(uint32_t* scalar, const uint8_t* bytes) {
    for (int i = 0; i < 8; i++) {
        scalar[7 - i] = (bytes[i * 4] << 24) | (bytes[i * 4 + 1] << 16) | 
                        (bytes[i * 4 + 2] << 8) | bytes[i * 4 + 3];
    }
}

__device__ void ec_point_double(uint32_t* x_out, uint32_t* y_out, const uint32_t* x, const uint32_t* y) {
    uint32_t lambda[8], temp[8], temp2[8];
    // lambda = (3x^2) / (2y)
    fe_mul(temp, x, x);
    fe_add(temp, temp, temp);
    fe_add(temp, temp, x);
    fe_add(temp2, y, y);
    // In practice, use inverse here (simplified for example)
    fe_copy(lambda, temp);

    // x_out = lambda^2 - 2x
    fe_mul(temp, lambda, lambda);
    fe_add(temp2, x, x);
    fe_sub(x_out, temp, temp2);

    // y_out = lambda(x - x_out) - y
    fe_sub(temp, x, x_out);
    fe_mul(temp, lambda, temp);
    fe_sub(y_out, temp, y);
}

__device__ void ec_point_add(uint32_t* x_out, uint32_t* y_out, const uint32_t* x1, const uint32_t* y1, const uint32_t* x2, const uint32_t* y2) {
    uint32_t lambda[8], temp[8], temp2[8];
    // lambda = (y2 - y1) / (x2 - x1)
    fe_sub(temp, y2, y1);
    fe_sub(temp2, x2, x1);
    // In practice, use inverse here (simplified for example)
    fe_copy(lambda, temp);

    // x_out = lambda^2 - x1 - x2
    fe_mul(temp, lambda, lambda);
    fe_add(temp2, x1, x2);
    fe_sub(x_out, temp, temp2);

    // y_out = lambda(x1 - x_out) - y1
    fe_sub(temp, x1, x_out);
    fe_mul(temp, lambda, temp);
    fe_sub(y_out, temp, y1);
}

__global__ void ec_point_multiply_batch_kernel(
    const uint32_t* scalars,
    uint32_t* points_x,
    uint32_t* points_y,
    size_t batch_size
) {
    int idx = blockIdx.x * blockDim.x + threadIdx.x;
    if (idx >= batch_size) return;

    const uint32_t* scalar = scalars + idx * 8;
    uint32_t* point_x = points_x + idx * 8;
    uint32_t* point_y = points_y + idx * 8;

    uint32_t result_x[8], result_y[8];
    fe_set_zero(result_x);
    fe_set_zero(result_y);

    uint32_t base_x[8], base_y[8];
    fe_copy(base_x, secp256k1_gx);
    fe_copy(base_y, secp256k1_gy);

    // NAF implementation
    int8_t naf[256];
    for (int i = 0; i < 256; i++) naf[i] = 0;
    uint32_t carry = 0;
    for (int i = 0; i < 8; i++) {
        for (int j = 0; j < 32; j++) {
            uint32_t bit = (scalar[i] >> j) & 1;
            naf[i * 32 + j] = (bit + carry) & 1 ? 1 : -1;
            carry = (bit + carry) >> 1;
        }
    }

    // Precomputation table
    uint32_t precomp_x[16][8], precomp_y[16][8];
    fe_copy(precomp_x[0], base_x);
    fe_copy(precomp_y[0], base_y);
    for (int i = 1; i < 16; i++) {
        ec_point_double(precomp_x[i], precomp_y[i], precomp_x[i-1], precomp_y[i-1]);
    }

    for (int i = 255; i >= 0; i--) {
        ec_point_double(result_x, result_y, result_x, result_y);
        if (naf[i] == 1) {
            ec_point_add(result_x, result_y, result_x, result_y, precomp_x[0], precomp_y[0]);
        } else if (naf[i] == -1) {
            uint32_t neg_y[8];
            fe_sub(neg_y, secp256k1_p, precomp_y[0]);
            ec_point_add(result_x, result_y, result_x, result_y, precomp_x[0], neg_y);
        }
    }

    fe_copy(point_x, result_x);
    fe_copy(point_y, result_y);
}

__global__ void generate_public_keys_batch_kernel(
    const uint8_t* private_keys,
    uint8_t* public_keys,
    bool compressed,
    size_t batch_size
) {
    int idx = blockIdx.x * blockDim.x + threadIdx.x;
    if (idx >= batch_size) return;

    const uint8_t* private_key = private_keys + idx * 32;
    uint8_t* public_key = public_keys + idx * (compressed ? 33 : 65);

    uint32_t scalar[8];
    bytes_to_scalar(scalar, private_key);

    uint32_t point_x[8], point_y[8];
    ec_point_multiply_batch_kernel_single(scalar, point_x, point_y);

    if (compressed) {
        public_key[0] = (point_y[0] & 1) ? 0x03 : 0x02;
        fe_to_bytes(public_key + 1, point_x);
    } else {
        public_key[0] = 0x04;
        fe_to_bytes(public_key + 1, point_x);
        fe_to_bytes(public_key + 33, point_y);
    }
}

__device__ void ec_point_multiply_batch_kernel_single(const uint32_t* scalar, uint32_t* point_x, uint32_t* point_y) {
    uint32_t result_x[8], result_y[8];
    fe_set_zero(result_x);
    fe_set_zero(result_y);

    uint32_t base_x[8], base_y[8];
    fe_copy(base_x, secp256k1_gx);
    fe_copy(base_y, secp256k1_gy);

    int8_t naf[256];
    for (int i = 0; i < 256; i++) naf[i] = 0;
    uint32_t carry = 0;
    for (int i = 0; i < 8; i++) {
        for (int j = 0; j < 32; j++) {
            uint32_t bit = (scalar[i] >> j) & 1;
            naf[i * 32 + j] = (bit + carry) & 1 ? 1 : -1;
            carry = (bit + carry) >> 1;
        }
    }

    uint32_t precomp_x[16][8], precomp_y[16][8];
    fe_copy(precomp_x[0], base_x);
    fe_copy(precomp_y[0], base_y);
    for (int i = 1; i < 16; i++) {
        ec_point_double(precomp_x[i], precomp_y[i], precomp_x[i-1], precomp_y[i-1]);
    }

    for (int i = 255; i >= 0; i--) {
        ec_point_double(result_x, result_y, result_x, result_y);
        if (naf[i] == 1) {
            ec_point_add(result_x, result_y, result_x, result_y, precomp_x[0], precomp_y[0]);
        } else if (naf[i] == -1) {
            uint32_t neg_y[8];
            fe_sub(neg_y, secp256k1_p, precomp_y[0]);
            ec_point_add(result_x, result_y, result_x, result_y, precomp_x[0], neg_y);
        }
    }

    fe_copy(point_x, result_x);
    fe_copy(point_y, result_y);
}

} // namespace bitcoin_miner