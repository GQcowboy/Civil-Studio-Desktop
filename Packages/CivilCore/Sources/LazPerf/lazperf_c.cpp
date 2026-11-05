#include "lazperf_c.h"
#include "lazperf/lazperf.hpp"
#include "lazperf/readers.hpp"
#include "lazperf/writers.hpp"
#include "lazperf/vlr.hpp"
#include "lazperf/header.hpp"
#include <cstdlib>
#include <cstring>
#include <vector>
#include <algorithm>

extern "C" {

int lzp_decompress_chunk(int format, int ebCount, const uint8_t *src, size_t srcLength,
                         uint8_t *out, size_t pointCount, size_t pointSize)
{
    (void)srcLength;
    try {
        lazperf::reader::chunk_decompressor d(format, ebCount, reinterpret_cast<const char *>(src));
        char *p = reinterpret_cast<char *>(out);
        for (size_t i = 0; i < pointCount; ++i, p += pointSize) d.decompress(p);
        return 0;
    } catch (...) {
        return 1;
    }
}

struct lzp_compressor {
    lazperf::writer::chunk_compressor impl;
    lzp_compressor(int f, int eb) : impl(f, eb) {}
};

lzp_compressor *lzp_compressor_create(int format, int ebCount)
{
    try { return new lzp_compressor(format, ebCount); } catch (...) { return nullptr; }
}

void lzp_compressor_add(lzp_compressor *c, const uint8_t *point)
{
    if (c) c->impl.compress(reinterpret_cast<const char *>(point));
}

static size_t copyOut(const std::vector<unsigned char> &v, uint8_t **out)
{
    *out = static_cast<uint8_t *>(std::malloc(v.empty() ? 1 : v.size()));
    if (!*out) return 0;
    if (!v.empty()) std::memcpy(*out, v.data(), v.size());
    return v.size();
}

size_t lzp_compressor_finish(lzp_compressor *c, uint8_t **out)
{
    *out = nullptr;
    if (!c) return 0;
    try { return copyOut(c->impl.done(), out); } catch (...) { return 0; }
}

void lzp_compressor_destroy(lzp_compressor *c) { delete c; }

namespace {
struct MemIn {
    const uint8_t *p; const uint8_t *end;
    void operator()(unsigned char *b, size_t n) {
        size_t avail = static_cast<size_t>(end - p);
        size_t take = std::min(avail, n);
        if (take) std::memcpy(b, p, take);
        if (take < n) std::memset(b + take, 0, n - take);
        p += take;
    }
};
}

int lzp_decompress_chunk_table(const uint8_t *src, size_t srcLength, size_t numChunks, int variable,
                               uint64_t *counts, uint64_t *sizes)
{
    try {
        MemIn in{src, src + srcLength};
        lazperf::InputCb cb = [&in](unsigned char *b, size_t n) { in(b, n); };
        std::vector<lazperf::chunk> chunks = lazperf::decompress_chunk_table(cb, numChunks, variable != 0);
        if (chunks.size() != numChunks) return 1;
        for (size_t i = 0; i < numChunks; ++i) {
            if (variable) counts[i] = chunks[i].count;
            sizes[i] = chunks[i].offset;
        }
        return 0;
    } catch (...) {
        return 1;
    }
}

size_t lzp_compress_chunk_table(const uint64_t *counts, const uint64_t *sizes, size_t numChunks,
                                int variable, uint8_t **out)
{
    *out = nullptr;
    try {
        std::vector<lazperf::chunk> chunks(numChunks);
        for (size_t i = 0; i < numChunks; ++i) { chunks[i].count = variable ? counts[i] : 0; chunks[i].offset = sizes[i]; }
        std::vector<unsigned char> buf;
        lazperf::OutputCb cb = [&buf](const unsigned char *b, size_t n) { buf.insert(buf.end(), b, b + n); };
        lazperf::compress_chunk_table(cb, chunks, variable != 0);
        return copyOut(buf, out);
    } catch (...) {
        return 0;
    }
}

size_t lzp_laz_vlr_payload(int format, int ebCount, uint32_t chunkSize, uint8_t **out)
{
    *out = nullptr;
    try {
        lazperf::laz_vlr v(format, ebCount, chunkSize);
        std::vector<char> d = v.data();
        std::vector<unsigned char> u(d.begin(), d.end());
        return copyOut(u, out);
    } catch (...) {
        return 0;
    }
}

int lzp_laz_vlr_parse(const uint8_t *payload, size_t length, uint32_t *chunkSize, uint16_t *compressor)
{
    try {
        lazperf::laz_vlr v;
        v.fill(reinterpret_cast<const char *>(payload), length);
        if (chunkSize) *chunkSize = v.chunk_size;
        if (compressor) *compressor = v.compressor;
        return v.valid() ? 0 : 1;
    } catch (...) {
        return 1;
    }
}

void lzp_free(void *p) { std::free(p); }

const char *lzp_version(void) { return "laz-perf 3.4.0"; }

} // extern "C"
