#pragma once
// Little-endian application records. The FPGA issues exactly one reply per input.
using U=unsigned;
using I=long long;
using W=unsigned long long;
struct Quote { U magic,seq,t,b,a,u,v,halt; };
struct Reply { U magic,seq,price,size; W bits; };
static_assert(sizeof(Quote)==32 && sizeof(Reply)==24 && sizeof(short)==2,"ABI");
#ifdef __CUDACC__
#define BOTH __host__ __device__ inline
#else
#define BOTH inline
#endif
BOTH bool bad(const Quote& q,U i,U last) {
    return q.magic!=0x3151424c || q.seq!=i || q.t<last || !q.b || q.a<=q.b ||
      !q.u || !q.v || ((q.a|q.u|q.v)>>30)!=0 || q.halt>1;
}
BOTH Reply order(const Quote& q,W sc,U override_code=0) {
    U d=U(sc>>54);
    bool reject=q.halt || q.a-q.b!=1 || (d==2 && q.v<1000) || (d==0 && q.u<1000);
    U st=override_code?override_code:reject?3:d==2?1:d==0?2:0;
    U px=st==1?q.a:st==2?q.b:0;
    return {0x314f424c,q.seq,px,px?1000u:0u,(sc<<8)|st};
}
BOTH short sat(I x){return short(x>32767?32767:x< -32768?-32768:x);}
BOTH I div100(I x){return x<0?-1-((-1-x)/100):x/100;}
BOTH short imb(const Quote& q){
    I num=(I(q.u)-q.v)*4096, den=I(q.u)+q.v;
    return short(num<0?-1-((-1-num)/den):num/den);
}
BOTH I flow(const Quote& q,const Quote& p){
    return I(q.b>=p.b?q.u:0)-(q.b<=p.b?p.u:0)-(q.a<=p.a?q.v:0)+(q.a>=p.a?p.v:0);
}
BOTH I mid(const Quote& q){return I(q.b)+q.a;}
BOTH void features(short* x,const Quote& q,const Quote& prev,const Quote& q4,
 const Quote& q16,const Quote& q32,short now,short i4,short i16,I f4,I f16){
    x[0]=sat(q.a-q.b); x[1]=sat(q.u/100); x[2]=sat(q.v/100); x[3]=now;
    x[4]=sat(div100(I(q.u)-prev.u)); x[5]=sat(div100(I(q.v)-prev.v));
    x[6]=sat(q.t-prev.t); x[7]=sat(mid(q)-mid(prev)); x[8]=sat(mid(q)-mid(q4));
    x[9]=sat(mid(q)-mid(q16)); x[10]=sat(mid(q)-mid(q32)); x[11]=i4; x[12]=i16;
    x[13]=sat(div100(f4)); x[14]=sat(div100(f16)); x[15]=sat(q.t-q32.t);
}
#ifndef __CUDACC_RTC__
#include <fstream>
#include <vector>
#include <string>
#include <stdexcept>
#include <cstdio>
#include <cstring>
#include <chrono>
#include <algorithm>
constexpr U N=4096;
template<typename T> std::vector<T> read_rows(std::string name){
    std::vector<T> a(N);
    std::ifstream s("build/path/"+name,std::ios::binary);
    if(!s.read(reinterpret_cast<char*>(a.data()),N*sizeof(T)) || s.peek()!=EOF)
        throw std::runtime_error("bad packet file "+name);
    return a;
}
inline void compare_rows(const Reply* a,const Reply* b,U n) {
    for(U i=0;i<n;i++) if(std::memcmp(a+i,b+i,sizeof(Reply)))
        throw std::runtime_error("packet mismatch row "+std::to_string(i));
}
inline double pct(std::vector<double> v,double f){
    std::sort(v.begin(),v.end()); return v[size_t((v.size()-1)*f)];
}
#endif
