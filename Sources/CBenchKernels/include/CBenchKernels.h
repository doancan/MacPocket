#ifndef CBENCHKERNELS_H
#define CBENCHKERNELS_H

#include <stddef.h>
#include <stdint.h>

/*
 Hot loops for MacPocket's memory benchmark and stress test. They live in C, compiled with -O3 in every build
 configuration, so a Debug build measures the same machine code as a Release build. Callers split work
 across threads; each function touches only the range it is given.
*/

/* STREAM-style kernels (McCalpin's methodology, independent implementation) over [begin, end). */
void mp_stream_copy(double *restrict c, const double *restrict a, size_t begin, size_t end);
void mp_stream_scale(double *restrict b, const double *restrict c, double scalar, size_t begin, size_t end);
void mp_stream_add(double *restrict c, const double *restrict a, const double *restrict b, size_t begin, size_t end);
void mp_stream_triad(double *restrict a, const double *restrict b, const double *restrict c, double scalar,
                     size_t begin, size_t end);

/*
 Links `count` slots of `stride_bytes` each in `buffer` into one random cycle (Sattolo's algorithm), so every
 load depends on the previous one and the hardware prefetcher cannot guess the next address.
 `stride_bytes` must be a multiple of sizeof(void *) and at least that big.
*/
void mp_chase_prepare(void *buffer, size_t count, size_t stride_bytes, uint64_t seed);
/* Follows the cycle `steps` times from the first slot; returns the final pointer so the loads stay live. */
void *mp_chase_run(void *buffer, size_t steps);

/* Fills `words` 64-bit words with a pattern unique to each address and pass; returns nothing. */
void mp_pattern_fill(uint64_t *words, size_t count, uint64_t base_index, uint64_t pass);
/* Counts the words that differ from what mp_pattern_fill wrote for the same arguments. */
size_t mp_pattern_verify(const uint64_t *words, size_t count, uint64_t base_index, uint64_t pass);

/*
 A mixed integer and floating-point loop that keeps one core's execution units busy for `rounds` rounds of
 fixed work. Callers run it in short slices and check for a stop request between them. Returns a value
 derived from the work so the compiler cannot drop it.
*/
uint64_t mp_stress_cpu(uint64_t rounds);

#endif
