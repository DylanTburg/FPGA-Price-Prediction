// Build with tools/gpu.py. All kernels produce three exact scores and a class.
#include <algorithm>
#include <chrono>
#include <cstdint>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>
#ifndef HOST_CHECK
#include <cuda_runtime.h>
#define HD __host__ __device__ __forceinline__
#else
#define HD inline
#endif
using namespace std;
using Word=unsigned long long;
struct alignas(16) Row { int16_t v[16]; };
static_assert(sizeof(Row)==32 && sizeof(Word)==8 && sizeof(unsigned)==4,"unexpected ABI");

HD Word pack_scores(int d,int f,int u) {
    unsigned label=d>=f && d>=u ? 0 : (f>=u ? 1 : 2);
    return (Word(label)<<54) | ((Word(u)&262143)<<36) | ((Word(f)&262143)<<18) | (Word(d)&262143);
}
HD Word decode(Word s) {
    return pack_scores(int(s&0xfffff)-131072,int((s>>20)&0xfffff)-131072,int((s>>40)&0xfffff)-131072);
}
#include "model.cuh"

struct Fixture {
    vector<Row> x;
    vector<Word> y;
    explicit Fixture(const string& name) {
        ifstream in("generated/"+name+".mem");
        string s;
        while(in>>s) {
            if(s.size()!=78 || s.find_first_not_of("0123456789abcdefABCDEF")!=string::npos)
                throw runtime_error("Malformed fixture");
            y.push_back(stoull(s.substr(0,14),nullptr,16));
            Row row{};
            for(int i=0;i<16;i++) {
                int a=stoi(s.substr(74-4*i,4),nullptr,16);
                row.v[i]=int16_t(a>=32768?a-65536:a);
            }
            x.push_back(row);
        }
        if(x.size()!=4096)throw runtime_error("Need 4096 rows in "+name);
    }
};
static void compare(const Fixture& f,const Word* p,int n) {
    for(int i=0;i<n;i++)if(p[i]!=f.y[i%4096])
        throw runtime_error("Score or class mismatch at event "+to_string(i));
}
static void check_specialization(const Fixture& f){
    for(int i=0;i<4096;i++){
        auto x=f.x[i]; Word s=0;
        for(int t=0;t<64;t++){
            unsigned idx=0;
            for(int k=0;k<6;k++){
                unsigned z=split_words[(t/32*6+k)*32+t%32];
                int cut=int((z&65535)^32768)-32768;
                idx|=(x.v[z>>16]>cut)<<k;
            }
            s+=table64[t*64+idx];
        }
        if(decode(s)!=f.y[i] || score<false>(x,table64,table32)!=f.y[i] ||
           score<true>(x,table64,table32)!=f.y[i])throw runtime_error("Generated table mismatch");
    }
}
#ifndef HOST_CHECK
static void checked(cudaError_t e,const char* call) {
    if(e!=cudaSuccess) throw runtime_error(string(call)+" : "+cudaGetErrorString(e));
}
#define CUDA_OK(call) checked((call),#call)
template<bool compact>
__global__ void per_event(const Row* __restrict__ x, Word* __restrict__ y, int n,
                          const Word* __restrict__ big, const unsigned* __restrict__ small) {
    int i=blockIdx.x*blockDim.x+threadIdx.x;
    if(i<n) y[i]=score<compact>(x[i],big,small);
}
__global__ void per_warp(const Row* __restrict__ x, Word* __restrict__ y,int n,
                         const Word* __restrict__ big,const unsigned* __restrict__ meta) {
    int i=(blockIdx.x*blockDim.x+threadIdx.x)/32;
    if(i>=n)return; // uniform exit per warp
    int lane=threadIdx.x&31;
    int value=x[i].v[lane&15];
    Word s=0;
    #pragma unroll
    for(int j=0;j<2;j++){
        unsigned idx=0;
        #pragma unroll
        for(int k=0;k<6;k++){
            unsigned z=meta[(6*j+k)*32+lane];
            int v=__shfl_sync(0xffffffffu,value,z>>16);
            idx|=(v>(int((z&65535)^32768)-32768))<<k;
        }
        s+=big[(32*j+lane)*64+idx];
    }
    #pragma unroll
    for(int d=16;d;d/=2)s+=__shfl_down_sync(0xffffffffu,s,d);
    if(!lane)y[i]=decode(s);
}
static const char* names[]={"thread64","thread32","warp64"};
constexpr int MAXN=1<<20;
struct Bench {
    Row *x,*hx;
    Word *y,*hy,*big;
    unsigned *small,*meta;
    cudaStream_t stream;
    cudaEvent_t begin_ev,end_ev;
    ofstream csv;
    Bench():csv("build/gpu/samples.csv"){
        if(!csv)throw runtime_error("Cannot open samples.csv");
        csv<<"mode,kernel,batch,sample,launches,us_per_batch,million_per_sec\n"<<setprecision(12);
        CUDA_OK(cudaStreamCreateWithFlags(&stream,cudaStreamNonBlocking));
        CUDA_OK(cudaEventCreate(&begin_ev)); CUDA_OK(cudaEventCreate(&end_ev));
        CUDA_OK(cudaMallocHost(&hx,MAXN*sizeof(Row))); CUDA_OK(cudaMallocHost(&hy,MAXN*sizeof(Word)));
        CUDA_OK(cudaMalloc(&x,MAXN*sizeof(Row))); CUDA_OK(cudaMalloc(&y,MAXN*sizeof(Word)));
        CUDA_OK(cudaMalloc(&big,sizeof(table64))); CUDA_OK(cudaMalloc(&small,sizeof(table32)));
        CUDA_OK(cudaMalloc(&meta,sizeof(split_words)));
        CUDA_OK(cudaMemcpy(big,table64,sizeof(table64),cudaMemcpyHostToDevice));
        CUDA_OK(cudaMemcpy(small,table32,sizeof(table32),cudaMemcpyHostToDevice));
        CUDA_OK(cudaMemcpy(meta,split_words,sizeof(split_words),cudaMemcpyHostToDevice));
        CUDA_OK(cudaDeviceSynchronize());
    }
    ~Bench(){
        cudaFreeHost(hx);cudaFreeHost(hy);cudaFree(x);cudaFree(y);cudaFree(big);cudaFree(small);cudaFree(meta);
        cudaEventDestroy(begin_ev);cudaEventDestroy(end_ev);cudaStreamDestroy(stream);
    }
    void launch(int k,int n) {
        constexpr int block=128;
        int grid=(n+block-1)/block;
        if(k==0)per_event<false><<<grid,block,0,stream>>>(x,y,n,big,small);
        if(k==1)per_event<true><<<grid,block,0,stream>>>(x,y,n,big,small);
        if(k==2)per_warp<<<(32*n+block-1)/block,block,0,stream>>>(x,y,n,big,meta);
    }
    void upload(int n){CUDA_OK(cudaMemcpyAsync(x,hx,n*sizeof(Row),cudaMemcpyHostToDevice,stream));}
    void download(int n){CUDA_OK(cudaMemcpyAsync(hy,y,n*sizeof(Word),cudaMemcpyDeviceToHost,stream));}
    void sync(){CUDA_OK(cudaStreamSynchronize(stream));}
    void check(const Fixture& f,const string& name) {
        copy(f.x.begin(),f.x.end(),hx);
        upload(4096);
        for(int k=0;k<3;k++){
            for(int n:{1,37,4096}){
                CUDA_OK(cudaMemsetAsync(y,255,4096*sizeof(Word),stream));
                launch(k,n); CUDA_OK(cudaGetLastError()); download(4096);sync();compare(f,hy,n);
                for(int j=n;j<4096;j++)if(hy[j]!=~Word(0))throw runtime_error("Tail overwritten");
            }
            cout<<"PASS "<<name<<" "<<names[k]<<" 4096 rows + two tail tests"<<endl;
        }
    }
    void sample(const Fixture& f,int n,bool transfer) {
        const int reps=transfer?1:min(256, max(2,2097152/n));
        const int trials=transfer?(n==1?501:21):5;
        const char* mode=transfer?"roundtrip":"resident";
        vector<double> times[3];
        upload(n);
        for(int k=0;k<3;k++) for(int j=0;j<5;j++){
            if(transfer)upload(n);
            launch(k,n);
            if(transfer)download(n);
        }
        sync();
        for(int trial=0;trial<trials;trial++)for(int j=0;j<3;j++){
            int k=(trial+j)%3;
            double us;
            if(transfer){
                auto a=chrono::steady_clock::now();
                upload(n); launch(k,n); download(n);sync();
                us=chrono::duration<double,micro>(chrono::steady_clock::now()-a).count();
            }else{
                CUDA_OK(cudaEventRecord(begin_ev,stream));
                for(int r=0;r<reps;r++)launch(k,n);
                CUDA_OK(cudaEventRecord(end_ev,stream)); CUDA_OK(cudaEventSynchronize(end_ev));
                float ms=0;
                CUDA_OK(cudaEventElapsedTime(&ms,begin_ev,end_ev));
                us=1000.0*ms/reps;
                download(n);sync();
            }
            CUDA_OK(cudaGetLastError());
            if(!(us>0))throw runtime_error("Invalid timing");
            compare(f,hy,n);
            times[k].push_back(us);
            csv<<mode<<','<<names[k]<<','<<n<<','<<trial+1<<','<<reps<<','<<us<<','<<n/us<<'\n';
        }
        for(int k=0;k<3;k++){
            auto& v=times[k];sort(v.begin(),v.end());
            auto med=v[v.size()/2];
            cout<<mode<<" "<<names[k]<<" batch "<<n<<" trials "<<trials<<" launches/trial "<<reps
                <<" median_us/batch "<<med<<" median_M/s "<<n/med<<" range_M/s "<<n/v.back()<<".."<<n/v.front();
            if(transfer && n==1)cout<<" p99_us "<<v[495];
            cout<<endl;
        }
    }
    void run(const Fixture& f){
        for(int i=0;i<MAXN;i++)hx[i]=f.x[i%4096];
        for(int n:{1,32,256,4096,65536,MAXN})sample(f,n,false);
        for(int n:{1,4096,65536,MAXN})sample(f,n,true);
        csv.close();if(!csv)throw runtime_error("Could not finish CSV");
    }
};
#endif
int main(int argc,char** argv)try{
    Fixture f("replay"),stress("stress");
    check_specialization(f);check_specialization(stress);
    cout<<"PASS host cross-check of three generated layouts on both fixtures"<<endl;
#ifndef HOST_CHECK
    int device=argc>1?stoi(argv[1]):0;
    int count=0,driver=0,runtime=0;
    CUDA_OK(cudaGetDeviceCount(&count));CUDA_OK(cudaDriverGetVersion(&driver));CUDA_OK(cudaRuntimeGetVersion(&runtime));
    for(int i=0;i<count;i++){
        cudaDeviceProp p{};CUDA_OK(cudaGetDeviceProperties(&p,i));
        cout<<"GPU "<<i<<" "<<p.name<<" capability "<<p.major<<"."<<p.minor<<" SMs "<<p.multiProcessorCount<<endl;
    }
    CUDA_OK(cudaSetDevice(device));
    cout<<"Selected GPU "<<device<<" driver API "<<driver<<" runtime "<<runtime<<fixed<<setprecision(4)<<endl;
    Bench b;b.check(f,"replay");b.check(stress,"stress");b.run(f);
    cout<<"PASS CUDA benchmark. Prepared replay inputs, all results checked."<<endl;
#endif
    return 0;
}catch(const exception& e){cerr<<"FAIL "<<e.what()<<endl;return 1;}
