// Exact AVX2 kernels. Each call handles one event with all 16 signed features.
#pragma once
#include "../build/avx_layout.hpp"

template<int L> inline __m256i predicate16(__m256i lo, __m256i hi) {
    __m256i features;
    if constexpr (sources[L]==1) {
        features=_mm256_shuffle_epi8(lo,_mm256_load_si256((const __m256i*)(mask0+32*L)));
    } else if constexpr (sources[L]==2) {
        features=_mm256_shuffle_epi8(hi,_mm256_load_si256((const __m256i*)(mask1+32*L)));
    } else {
        auto a=_mm256_shuffle_epi8(lo,_mm256_load_si256((const __m256i*)(mask0+32*L)));
        auto b=_mm256_shuffle_epi8(hi,_mm256_load_si256((const __m256i*)(mask1+32*L)));
        features=_mm256_or_si256(a,b);
    }
    auto gt=_mm256_cmpgt_epi16(features,_mm256_load_si256((const __m256i*)(cuts16+16*L)));
    return _mm256_and_si256(gt,_mm256_set1_epi16(1<<(L%6)));
}

template<int G> inline __m256i index16(__m256i lo,__m256i hi) {
    constexpr int L=6*G;
    auto p=_mm256_or_si256(predicate16<L>(lo,hi),predicate16<L+1>(lo,hi));
    auto q=_mm256_or_si256(predicate16<L+2>(lo,hi),predicate16<L+3>(lo,hi));
    auto r=_mm256_or_si256(predicate16<L+4>(lo,hi),predicate16<L+5>(lo,hi));
    return _mm256_or_si256(_mm256_or_si256(p,q),r);
}
template<int G> inline __m256i pair_sum(__m256i lo,__m256i hi) {
    auto ix=index16<G>(lo,hi);
    auto offset=_mm256_setr_epi16(0,64,128,192,256,320,384,448,512,576,640,704,768,832,896,960);
    ix=_mm256_or_si256(ix,offset);
    auto ev=_mm256_and_si256(ix,_mm256_set1_epi32(65535));
    auto od=_mm256_srli_epi32(ix,16);
    auto a=_mm256_i32gather_epi32(leaf32+1024*G,ev,4);
    auto b=_mm256_i32gather_epi32(leaf32+1024*G,od,4);
    return _mm256_add_epi32(a,b);
}
static inline int sum8(__m256i x) {
    auto v=_mm_add_epi32(_mm256_castsi256_si128(x),_mm256_extracti128_si256(x,1));
    v=_mm_add_epi32(v,_mm_srli_si128(v,8));
    v=_mm_add_epi32(v,_mm_srli_si128(v,4));
    return _mm_cvtsi128_si32(v);
}
static inline uint64_t result32(int d,int f,int residual) {
    int u=residual-d-f;
    uint64_t label=unsigned((f>d)&(f>=u)) + 2u*unsigned((u>d)&(u>f));
    return (label<<54)|((uint64_t(u)&0x3ffff)<<36)|((uint64_t(f)&0x3ffff)<<18)|(d&0x3ffff);
}
static inline uint64_t reduce32(__m256i x) {
    auto a=_mm256_and_si256(x,_mm256_set1_epi32(8191));
    auto b=_mm256_and_si256(_mm256_slli_epi32(x,3),_mm256_set1_epi32(8191<<16));
    // Each total fits 16 bits as proved by the generator.
    unsigned df=unsigned(sum8(_mm256_or_si256(a,b)));
    int residual=sum8(_mm256_srli_epi32(x,26))-64;
    return result32(int(df&65535)+bias_d,int(df>>16)+bias_f,residual);
}
NOINLINE uint64_t gathered(const int16_t* x) {
    auto lo=_mm256_broadcastsi128_si256(_mm_loadu_si128((const __m128i*)x));
    auto hi=_mm256_broadcastsi128_si256(_mm_loadu_si128((const __m128i*)(x+8)));
    auto ab=_mm256_add_epi32(pair_sum<0>(lo,hi),pair_sum<1>(lo,hi));
    auto cd=_mm256_add_epi32(pair_sum<2>(lo,hi),pair_sum<3>(lo,hi));
    return reduce32(_mm256_add_epi32(ab,cd));
}

// Same 16 KiB layout with ordinary scalar loads, for CPUs where gathers cost more.
NOINLINE uint64_t indexed(const int16_t* x) {
    auto lo=_mm256_broadcastsi128_si256(_mm_loadu_si128((const __m128i*)x));
    auto hi=_mm256_broadcastsi128_si256(_mm_loadu_si128((const __m128i*)(x+8)));
    alignas(32) uint16_t ix[64];
    _mm256_store_si256((__m256i*)(ix+0),index16<0>(lo,hi));
    _mm256_store_si256((__m256i*)(ix+16),index16<1>(lo,hi));
    _mm256_store_si256((__m256i*)(ix+32),index16<2>(lo,hi));
    _mm256_store_si256((__m256i*)(ix+48),index16<3>(lo,hi));
    alignas(32) int lanes[8]={};
    for(int i=0;i<64;i+=16) {
        for(int j=0;j<8;j++) {
            int k=i+2*j;
            lanes[j]+=leaf32[64*k+ix[k]]+leaf32[64*(k+1)+ix[k+1]];
        }
    }
    return reduce32(_mm256_load_si256((const __m256i*)lanes));
}
