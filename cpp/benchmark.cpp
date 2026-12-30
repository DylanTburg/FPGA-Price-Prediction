// C++17, x86-64. No I/O or feature generation inside the latency timers.
#include <algorithm>
#include <array>
#include <atomic>
#include <chrono>
#include <cstdint>
#include <cstdlib>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>
#include <immintrin.h>
#ifdef _WIN32
#define NOMINMAX
#include <windows.h>
#include <intrin.h>
#define NOINLINE __declspec(noinline)
#else
#include <sched.h>
#define NOINLINE __attribute__((noinline))
#endif
#include "../generated/model.hpp"
using namespace std;
using Clock=chrono::steady_clock;
using Row=array<int16_t,16>;
using Fn=uint64_t(*)(const int16_t*);
volatile uint64_t sink=0;

static uint64_t finish(uint64_t packed_sum){
    const int a=int(packed_sum&0xfffff)-131072;
    const int b=int((packed_sum>>20)&0xfffff)-131072;
    const int c=int((packed_sum>>40)&0xfffff)-131072;
    const uint64_t label=(a>=b && a>=c)?0:(b>=c?1:2);
    return (label<<54)|((uint64_t(c)&0x3ffff)<<36)|((uint64_t(b)&0x3ffff)<<18)|(a&0x3ffff);
}
NOINLINE uint64_t scalar(const int16_t *x){
    uint64_t s=0;
    for(int t=0;t<64;++t){
        unsigned index=0;
        for(int k=0;k<6;++k)index|=(x[feature_id[t][k]]>threshold[t][k])<<k;
        s+=packed[t][index];
    }
    return finish(s);
}
NOINLINE uint64_t specialized(const int16_t *x){return finish(compiled_sum(x));}

#ifdef USE_AVX2
// Each group computes all six predicates for 16 trees in parallel within one event.
// Shuffles select a signed feature from either half of the 32-byte input.
template<int K> inline __m256i level(int g,__m256i lo,__m256i hi){
    auto a=_mm256_shuffle_epi8(lo,_mm256_load_si256((const __m256i*)pick0[g][K]));
    auto b=_mm256_shuffle_epi8(hi,_mm256_load_si256((const __m256i*)pick1[g][K]));
    auto gt=_mm256_cmpgt_epi16(_mm256_or_si256(a,b),_mm256_load_si256((const __m256i*)borders[g][K]));
    return _mm256_and_si256(gt,_mm256_set1_epi16(1<<K));
}
inline __m256i indexes(int g,__m256i a,__m256i b){
    auto m=_mm256_or_si256(level<0>(g,a,b),level<1>(g,a,b));
    auto n=_mm256_or_si256(level<2>(g,a,b),level<3>(g,a,b));
    auto p=_mm256_or_si256(level<4>(g,a,b),level<5>(g,a,b));
    return _mm256_or_si256(m,_mm256_or_si256(n,p));
}
NOINLINE uint64_t simd(const int16_t *x){
    const auto a=_mm256_broadcastsi128_si256(_mm_loadu_si128((const __m128i*)x));
    const auto b=_mm256_broadcastsi128_si256(_mm_loadu_si128((const __m128i*)(x+8)));
    uint64_t sum=0;
    for(int g=0;g<4;++g){
        alignas(32) uint16_t idx[16];
        _mm256_store_si256((__m256i*)idx,indexes(g,a,b));
        uint64_t u=0,v=0,w=0,z=0;
        for(int j=0;j<16;j+=4){
            u+=packed[g*16+j][idx[j]];v+=packed[g*16+j+1][idx[j+1]];
            w+=packed[g*16+j+2][idx[j+2]];z+=packed[g*16+j+3][idx[j+3]];
        }
        sum+=u+v+w+z;
    }
    return finish(sum);
}
#include "fast_avx.hpp"
#endif
static vector<pair<string,Fn>> kernels={{"scalar",scalar},{"unrolled",specialized}
#ifdef USE_AVX2
 ,{"avx2",simd},{"indexed32",indexed},{"gather32",gathered}
#endif
};
static void pin(int cpu){
    if(cpu<0)return;
#ifdef _WIN32
    bool ok=cpu<int(sizeof(DWORD_PTR)*8) && SetThreadAffinityMask(GetCurrentThread(),DWORD_PTR(1)<<cpu)!=0;
#else
    cpu_set_t set; CPU_ZERO(&set);if(cpu<CPU_SETSIZE)CPU_SET(cpu,&set);
    bool ok=cpu<CPU_SETSIZE && sched_setaffinity(0,sizeof(set),&set)==0;
#endif
    if(!ok)throw runtime_error("Cannot pin to selected logical CPU");
}
static vector<Row> load(string path){
    ifstream in(path);
    vector<Row> all;
    string line;
    while(in>>line){
        if(line.size()!=78)throw runtime_error("Malformed vector in "+path);
        uint64_t expected=stoull(line.substr(0,14),nullptr,16);
        Row x{};
        for(int j=0;j<16;++j){
            auto raw=stoi(line.substr(74-j*4,4),nullptr,16);
            x[j]=int16_t(raw>=32768?raw-65536:raw);
        }
        for(auto &k:kernels)if(k.second(x.data())!=expected)
            throw runtime_error(k.first+" mismatch at "+path+" row "+to_string(all.size()));
        all.push_back(x);
    }
    if(all.size()!=4096)throw runtime_error("Need exactly 4096 rows from "+path);
    cout<<"PASS "<<path<<" all scores and classes ("<<all.size()<<" rows)\n";
    return all;
}
static inline uint64_t tick(){
    atomic_signal_fence(memory_order_seq_cst);
    _mm_lfence();auto t=__rdtsc();_mm_lfence();
    atomic_signal_fence(memory_order_seq_cst);
    return t;
}
static double calibrate(){
    auto s=Clock::now();auto a=tick();
    while(Clock::now()-s<chrono::milliseconds(150)){}
    auto b=tick();auto end=Clock::now();
    return chrono::duration<double,nano>(end-s).count()/double(b-a);
}
NOINLINE uint64_t empty_call(const int16_t* x){return uint16_t(x[0]);}
static void bench(string name,Fn fn,const vector<Row>& rows,double factor,int rounds,ofstream& raw){
    uint64_t check=0;
    for(int p=0;p<4;++p)for(auto &x:rows)check+=fn(x.data());
    vector<uint64_t> times(rounds*rows.size());size_t i=0;
    for(int p=0;p<rounds;++p)for(auto &x:rows){
        const int16_t* ptr=x.data();
        auto a=tick();auto out=fn(ptr);auto b=tick();
        times[i++]=b-a;check+=out;
    }
    // Independent requests with no per-call fences. Consume all results.
    auto before=Clock::now();
    for(int p=0;p<rounds*4;++p)for(auto &x:rows)check+=fn(x.data());
    double seconds=chrono::duration<double>(Clock::now()-before).count();
    sink=check;
    if(raw)for(auto v:times)raw<<name<<','<<v<<','<<v*factor<<'\n';
    sort(times.begin(),times.end());
    double mean=0;for(auto v:times)mean+=v*factor/times.size();
    cout<<name<<" ns min/median/p99/p99.9/max/mean ";
    for(double q:{0.,.5,.99,.999,1.})cout<<times[size_t((times.size()-1)*q)]*factor<<" ";
    cout<<mean<<"   stream M/s "<<times.size()*4e-6/seconds<<"\n";
}
static void fixture_mock(const vector<Row>& rows){
    ifstream in("generated/outcomes.txt");
    int trips=0,pnl=0;
    for(auto& row:rows){
        int short_move,long_move;
        if(!(in>>short_move>>long_move))throw runtime_error("Missing paired price outcomes");
        int label=int(kernels.back().second(row.data())>>54);
        if(label==1)continue;
        ++trips;
        pnl+=label==0?short_move:long_move;
    }
    cout<<"Paired 4096 mock origins, entry +1 exit +10, round trips "<<trips<<" gross ticks "<<pnl<<"\n";
}
static void mock(){
    // One unit crosses at t+1, liquidates at t+10. No overlapping positions.
    // Always use executable sides. No depth, matching, fee or queue simulation.
    for(int d:{9,10}){
        ifstream in("data/mock"+to_string(d)+".bin",ios::binary);
        if(!in)throw runtime_error("Run the ML reproduction first to create mock inputs");
        array<int16_t,20> x{};int n=0,trades=0,wins=0;int64_t pnl=0;
        while(in.read(reinterpret_cast<char*>(x.data()),sizeof(x))){
            ++n;auto y=kernels.back().second(x.data());
            if(y!=scalar(x.data()))throw runtime_error("Mock CPU mismatch");
            int action=int(y>>54);
            if(action==1)continue;
            int move=action==2 ? x[18]-x[17] : x[16]-x[19];
            ++trades;pnl+=move;wins+=move>0;
        }
        if(!in.eof()||in.gcount()||!n)throw runtime_error("Mock data truncated");
        cout<<"Jan "<<d<<" origins "<<n<<", round trips "<<trades<<", profitable "<<wins
            <<", gross ticks "<<pnl<<", ticks/trade "<<double(pnl)/max(1,trades)<<"\n";
    }
}
#ifndef LUTBOOK_SHARED
// Preserve chronological input order while forcing each address to depend
// on the preceding result. Time an entire pass to amortize TSC fences.
static void chain(const string& name,Fn fn,const vector<Row>& rows,double factor,int rounds) {
    vector<uint16_t> link(rows.size());
    uint64_t gold=0;
    for(size_t i=0;i<rows.size();++i) {
        auto y=fn==empty_call ? empty_call(rows[i].data()) : scalar(rows[i].data());
        link[i]=uint16_t((i+1)^(y&4095));
        gold+=y;
    }
    vector<double> costs;
    for(int p=-4;p<rounds;++p) {
        unsigned index=0;
        uint64_t sum=0;
        auto a=tick();
        for(size_t k=0;k<rows.size();++k) {
            auto y=fn(rows[index].data());
            sum+=y;
            index=(unsigned(y)^link[index])&4095;
        }
        auto b=tick();
        if(index!=0 || sum!=gold)throw runtime_error(name+" dependency check failed");
        if(p>=0)costs.push_back((b-a)*factor/rows.size());
    }
    sort(costs.begin(),costs.end());
    cout<<name<<" dependent ns/event median pass "
        <<(costs[(rounds-1)/2]+costs[rounds/2])/2<<" including link"<<endl;
}
int main(int argc,char** argv)try{
    int cpu=-1,rounds=32;bool run_mock=false;
    for(int i=1;i<argc;++i){
        string s=argv[i];
        if(s=="--cpu"&&i+1<argc)cpu=stoi(argv[++i]);
        else if(s=="--rounds"&&i+1<argc)rounds=stoi(argv[++i]);
        else if(s=="--mock")run_mock=true;
        else throw runtime_error("Usage: bench [--cpu N] [--rounds 1..1000] [--mock]");
    }
    if(rounds<1||rounds>1000)throw runtime_error("Bad rounds");
    pin(cpu);
    auto rows=load("generated/replay.mem");load("generated/stress.mem");
    fixture_mock(rows);
    auto factor=calibrate();
    cout<<fixed<<setprecision(3)<<"CPU "<<cpu<<" (-1 = unpinned), TSC ticks/ns "<<1/factor
        <<", raw batch-one n="<<rows.size()*rounds<<" per kernel\n";
    ofstream raw("build/cpu.csv");
    if(!raw)throw runtime_error("Create build folder and close cpu.csv");
    raw<<"kernel,tsc_ticks,ns\n";
    bench("timer+call",empty_call,rows,factor,rounds,raw);
    for(auto& k:kernels)bench(k.first,k.second,rows,factor,rounds,raw);
    chain("control",empty_call,rows,factor,rounds);
    for(auto& k:kernels)chain(k.first,k.second,rows,factor,rounds);
    if(run_mock)mock();
    return 0;
}catch(const exception& e){cerr<<"FAIL "<<e.what()<<'\n';return 1;}

#endif
