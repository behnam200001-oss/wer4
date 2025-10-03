#include "ripemd160.h"

namespace bitcoin_miner {

void RIPEMD160::init() {
    h[0] = 0x67452301;
    h[1] = 0xefcdab89;
    h[2] = 0x98badcfe;
    h[3] = 0x10325476;
    h[4] = 0xc3d2e1f0;
}

void RIPEMD160::update(const uint8_t* data, size_t len) {
    size_t i = 0;
    while (i < len) {
        size_t bytes_to_copy = min(64 - buffer_pos, len - i);
        memcpy(buffer + buffer_pos, data + i, bytes_to_copy);
        buffer_pos += bytes_to_copy;
        i += bytes_to_copy;

        if (buffer_pos == 64) {
            transform(buffer);
            buffer_pos = 0;
            total_len += 64;
        }
    }
    total_len += len;
}

void RIPEMD160::final(uint8_t* hash) {
    buffer[buffer_pos++] = 0x80;
    if (buffer_pos > 56) {
        while (buffer_pos < 64) {
            buffer[buffer_pos++] = 0;
        }
        transform(buffer);
        buffer_pos = 0;
    }
    while (buffer_pos < 56) {
        buffer[buffer_pos++] = 0;
    }

    uint64_t bits = total_len * 8;
    for (int i = 0; i < 8; i++) {
        buffer[56 + i] = (bits >> (56 - i * 8)) & 0xFF;
    }
    transform(buffer);

    for (int i = 0; i < 5; i++) {
        hash[i * 4] = h[i] & 0xFF;
        hash[i * 4 + 1] = (h[i] >> 8) & 0xFF;
        hash[i * 4 + 2] = (h[i] >> 16) & 0xFF;
        hash[i * 4 + 3] = (h[i] >> 24) & 0xFF;
    }
}

void RIPEMD160::transform(uint8_t* block) {
    uint32_t w[16];
    for (int i = 0; i < 16; i++) {
        w[i] = (block[i * 4] << 24) | (block[i * 4 + 1] << 16) | 
               (block[i * 4 + 2] << 8) | block[i * 4 + 3];
    }

    uint32_t a = h[0], b = h[1], c = h[2], d = h[3], e = h[4];
    uint32_t a2 = h[0], b2 = h[1], c2 = h[2], d2 = h[3], e2 = h[4];
    uint32_t temp;

    for (int i = 0; i < 80; i++) {
        int round = i / 16;
        temp = a + f(b, c, d, round) + w[r[i]] + k[round];
        temp = (temp << s[i]) | (temp >> (32 - s[i]));
        temp += e;
        a = e; e = d; d = (c << 10) | (c >> 22); c = b; b = temp;

        temp = a2 + f(b2, c2, d2, 4 - round) + w[r[i]] + k2[round];
        temp = (temp << s2[i]) | (temp >> (32 - s2[i]));
        temp += e2;
        a2 = e2; e2 = d2; d2 = (c2 << 10) | (c2 >> 22); c2 = b2; b2 = temp;
    }

    temp = h[1] + c + d2;
    h[1] = h[2] + d + e2;
    h[2] = h[3] + e + a2;
    h[3] = h[4] + a + b2;
    h[4] = h[0] + b + c2;
    h[0] = temp;
}

uint32_t RIPEMD160::f(uint32_t x, uint32_t y, uint32_t z, int round) {
    switch (round) {
        case 0: return x ^ y ^ z;
        case 1: return (x & y) | (~x & z);
        case 2: return (x | ~y) ^ z;
        case 3: return (x & z) | (y & ~z);
        case 4: return x ^ (y | ~z);
        default: return 0;
    }
}

const uint32_t RIPEMD160::k[5] = {
    0x00000000, 0x5a827999, 0x6ed9eba1, 0x8f1bbcdc, 0xa953fd4e
};

const uint32_t RIPEMD160::k2[5] = {
    0x50a28be6, 0x5c4dd124, 0x6d703ef3, 0x7a6d76e9, 0x00000000
};

const int RIPEMD160::r[80] = {
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15,
    7, 4, 13, 1, 10, 6, 15, 3, 12, 0, 9, 5, 2, 14, 11, 8,
    3, 10, 14, 4, 9, 15, 8, 1, 2, 7, 0, 6, 13, 11, 5, 12,
    1, 9, 11, 10, 0, 8, 12, 4, 13, 3, 7, 15, 14, 5, 6, 2,
    4, 0, 5, 9, 7, 12, 2, 10, 14, 1, 3, 8, 11, 6, 15, 13
};

const int RIPEMD160::s[80] = {
    11, 14, 15, 12, 5, 8, 7, 9, 11, 13, 14, 15, 6, 7, 9, 8,
    7, 6, 8, 13, 11, 9, 7, 15, 7, 12, 15, 9, 11, 7, 13, 12,
    11, 13, 6, 7, 14, 9, 13, 15, 14, 8, 13, 6, 5, 12, 7, 5,
    11, 12, 14, 15, 14, 15, 9, 8, 9, 14, 5, 6, 8, 6, 5, 12,
    9, 15, 5, 11, 6, 8, 13, 12, 5, 12, 13, 14, 11, 8, 5, 6
};

const int RIPEMD160::s2[80] = {
    8, 9, 9, 11, 13, 15, 15, 5, 7, 7, 8, 11, 14, 14, 12, 6,
    9, 13, 15, 7, 12, 8, 9, 11, 7, 7, 12, 7, 6, 15, 13, 11,
    9, 7, 15, 11, 8, 6, 6, 14, 12, 13, 5, 14, 13, 13, 7, 5,
    15, 5, 8, 11, 14, 14, 6, 14, 6, 9, 12, 9, 12, 5, 15, 8,
    8, 5, 12, 9, 12, 5, 14, 6, 8, 13, 6, 5, 15, 13, 11, 11
};

} // namespace bitcoin_miner