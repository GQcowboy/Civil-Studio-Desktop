// C interface over laz-perf (Apache-2.0, https://github.com/hobuinc/laz-perf)
// for CivilCore's LAS/LAZ/COPC reader and writer. Every function is
// exception-safe: failures return a non-zero code or NULL.
#ifndef LAZPERF_C_H
#define LAZPERF_C_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Decompresses one LAZ chunk of `pointCount` points of `pointSize` bytes each
/// (the LAS point record size including extra bytes) into `out`.
/// `src` points at the chunk's compressed bytes; `ebCount` is the number of
/// extra bytes per point. Returns 0 on success, 1 on a decode error.
int lzp_decompress_chunk(int format, int ebCount, const uint8_t *src, size_t srcLength,
                         uint8_t *out, size_t pointCount, size_t pointSize);

/// Streaming compressor for one chunk.
typedef struct lzp_compressor lzp_compressor;
lzp_compressor *lzp_compressor_create(int format, int ebCount);
void lzp_compressor_add(lzp_compressor *c, const uint8_t *point);
/// Finishes the chunk; `*out` receives a malloc'd buffer (free with lzp_free) and the byte count is returned.
size_t lzp_compressor_finish(lzp_compressor *c, uint8_t **out);
void lzp_compressor_destroy(lzp_compressor *c);

/// Decodes a LAZ chunk table body (the bytes after the 8-byte version/count
/// header). `counts` and `sizes` must hold `numChunks` entries; for fixed-size
/// tables `counts` is left untouched. Returns 0 on success.
int lzp_decompress_chunk_table(const uint8_t *src, size_t srcLength, size_t numChunks, int variable,
                               uint64_t *counts, uint64_t *sizes);

/// Encodes a chunk table body; `*out` is malloc'd. Returns the byte count (0 on failure).
size_t lzp_compress_chunk_table(const uint64_t *counts, const uint64_t *sizes, size_t numChunks,
                                int variable, uint8_t **out);

/// The payload of the "laszip encoded" VLR (user id "laszip encoded", record 22204)
/// for the given point format, extra byte count and chunk size (0xFFFFFFFF = variable).
size_t lzp_laz_vlr_payload(int format, int ebCount, uint32_t chunkSize, uint8_t **out);

/// Parses a laszip VLR payload: returns 0 and fills chunkSize/compressor on success.
int lzp_laz_vlr_parse(const uint8_t *payload, size_t length, uint32_t *chunkSize, uint16_t *compressor);

void lzp_free(void *p);

/// laz-perf version string.
const char *lzp_version(void);

#ifdef __cplusplus
}
#endif
#endif
