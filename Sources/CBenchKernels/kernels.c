#include "CBenchKernels.h"

void
mp_stream_copy(double *restrict c, const double *restrict a, size_t begin, size_t end)
{
    for (size_t j = begin; j < end; j++)
        c[j] = a[j];
}

void
mp_stream_scale(double *restrict b, const double *restrict c, double scalar, size_t begin, size_t end)
{
    for (size_t j = begin; j < end; j++)
        b[j] = scalar * c[j];
}

void
mp_stream_add(double *restrict c, const double *restrict a, const double *restrict b, size_t begin, size_t end)
{
    for (size_t j = begin; j < end; j++)
        c[j] = a[j] + b[j];
}

void
mp_stream_triad(double *restrict a, const double *restrict b, const double *restrict c, double scalar,
                size_t begin, size_t end)
{
    for (size_t j = begin; j < end; j++)
        a[j] = b[j] + scalar * c[j];
}

static uint64_t
splitmix64(uint64_t *state)
{
    uint64_t z = (*state += 0x9E3779B97F4A7C15ULL);
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ULL;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBULL;
    return z ^ (z >> 31);
}

void
mp_chase_prepare(void *buffer, size_t count, size_t stride_bytes, uint64_t seed)
{
    if (count == 0)
        return;
    char *base = buffer;
    /* Each slot first holds its own index; Sattolo's shuffle turns the identity into a single cycle. */
    for (size_t i = 0; i < count; i++)
        *(size_t *)(base + i * stride_bytes) = i;
    uint64_t state = seed;
    for (size_t i = count - 1; i > 0; i--)
    {
        size_t j = (size_t)(splitmix64(&state) % i);
        size_t *slot_i = (size_t *)(base + i * stride_bytes);
        size_t *slot_j = (size_t *)(base + j * stride_bytes);
        size_t swap = *slot_i;
        *slot_i = *slot_j;
        *slot_j = swap;
    }
    /* Slot i now names its successor index; replace indices with addresses. */
    for (size_t i = 0; i < count; i++)
    {
        size_t next = *(size_t *)(base + i * stride_bytes);
        *(void **)(base + i * stride_bytes) = base + next * stride_bytes;
    }
}

void *
mp_chase_run(void *buffer, size_t steps)
{
    void **cursor = buffer;
    for (size_t i = 0; i < steps; i++)
        cursor = *cursor;
    return cursor;
}

static inline uint64_t
pattern_word(uint64_t index, uint64_t pass)
{
    uint64_t state = index ^ (pass * 0xD6E8FEB86659FD93ULL);
    return splitmix64(&state);
}

void
mp_pattern_fill(uint64_t *words, size_t count, uint64_t base_index, uint64_t pass)
{
    for (size_t i = 0; i < count; i++)
        words[i] = pattern_word(base_index + i, pass);
}

size_t
mp_pattern_verify(const uint64_t *words, size_t count, uint64_t base_index, uint64_t pass)
{
    size_t mismatches = 0;
    for (size_t i = 0; i < count; i++)
        mismatches += words[i] != pattern_word(base_index + i, pass);
    return mismatches;
}

uint64_t
mp_stress_cpu(uint64_t rounds)
{
    /* Independent dependency chains keep both the integer and the floating-point pipes full. */
    uint64_t a = 0x243F6A8885A308D3ULL, b = 0x13198A2E03707344ULL;
    double x = 1.0001, y = 0.9999, z = 1.0, w = 1.0;
    for (uint64_t round = 0; round < rounds; round++)
    {
        for (int i = 0; i < 4096; i++)
        {
            a = a * 6364136223846793005ULL + 1442695040888963407ULL;
            b ^= b << 13;
            b ^= b >> 7;
            b ^= b << 17;
            x = x * y + 1e-9;
            z = z * 0.999999 + w * 1e-6;
            w = w * 1.000001 - x * 1e-7;
            y = y * 1.0000001 - 1e-10;
        }
    }
    return a ^ b ^ (uint64_t)(x * 1e6) ^ (uint64_t)(z * 1e6) ^ (uint64_t)(w * 1e6);
}
