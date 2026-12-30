#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#endif
#include <cuda_runtime.h>
#include "common.h"
#include "net/server.h"
#include "tables.h"
// One warp reconstructs one feature vector from current and previous raw quotes.
// Earlier rows are read-only. An independent prepass locates the first bad packet.
__device__ U splits_d[384];
__device__ W leaves_d[4096];
__global__ void validate(const Quote* q,U n,U* stop){
    U i=threadIdx.x+blockIdx.x*blockDim.x;
    if(i<n && bad(q[i],i,i?q[i-1].t:0)) atomicMin(stop,i);
}
template<bool one> __global__ void predict(const Quote* input,Reply* out,U n,const U* stop,U base){
    U i=base+(blockIdx.x*blockDim.x+threadIdx.x)/32;
    U lane=threadIdx.x&31;
    if(i>=base+n) return;
    const Quote* q=input+i;
    bool invalid=one ? bad(*q,i,i?q[-1].t:0) : (i>=*stop);
    if(invalid || i<32){
        if(!lane) out[i-base]=order(*q,0,invalid?5:4);
        return;
    }
    I v=0;
    if(lane<16){
        const Quote* p=q-lane;
        v=flow(*p,p[-1]);
    }
    I a=lane<4?v:0;
    for(int d=8;d;d>>=1){
        v+=__shfl_down_sync(0xffffffff,v,d);
        a+=__shfl_down_sync(0xffffffff,a,d);
    }
    __shared__ short rows[4][16];
    short* x=rows[threadIdx.x/32];
    short ratio=0;
    if(lane<3) ratio=imb(q[lane==0?0:lane==1?-4:-16]);
    int r4=__shfl_sync(0xffffffff,int(ratio),1);
    int r16=__shfl_sync(0xffffffff,int(ratio),2);
    if(!lane) features(x,*q,q[-1],q[-4],q[-16],q[-32],ratio,short(r4),short(r16),a,v);
    __syncwarp();
    W sum=0;
    #pragma unroll
    for(U t=lane;t<64;t+=32){
        U k=0;
        #pragma unroll
        for(U l=0;l<6;l++){
            U s=splits_d[6*t+l];
            k|=U(x[s>>16]>short(s&65535))<<l;
        }
        sum+=leaves_d[64*t+k];
    }
    for(int d=16;d;d>>=1) sum+=__shfl_down_sync(0xffffffff,sum,d);
    if(!lane){
        int down=int(sum&0xfffff)-131072,flat=int((sum>>20)&0xfffff)-131072,up=int(sum>>40)-131072;
        W label=down>=flat && down>=up?0:flat>=up?1:2;
        W bits=(label<<54)|((W(up)&0x3ffff)<<36)|((W(flat)&0x3ffff)<<18)|(down&0x3ffff);
        out[i-base]=order(*q,bits);
    }
}

#define GPU(op) do {cudaError_t e_=(op);if(e_!=cudaSuccess) throw std::runtime_error(std::string(#op)+" "+cudaGetErrorString(e_));}while(0)
int main(int argc,char** argv)try{
    cudaDeviceProp p{};
    GPU(cudaGetDeviceProperties(&p,0));
    printf("CUDA %s\n",p.name);
    GPU(cudaMemcpyToSymbol(splits_d,splits_h,sizeof(splits_h)));
    GPU(cudaMemcpyToSymbol(leaves_d,leaves_h,sizeof(leaves_h)));
    Quote *q,*h;
    Reply *o,*r;
    U* stop;
    GPU(cudaMalloc(&q,N*sizeof(Quote))); GPU(cudaMalloc(&o,N*sizeof(Reply))); GPU(cudaMalloc(&stop,sizeof(U)));
    GPU(cudaMallocHost(&h,N*sizeof(Quote))); GPU(cudaMallocHost(&r,N*sizeof(Reply)));
    if(argc>1){
        return serve(std::string(argv[1])=="loop",[](){},[&](Quote* current,U i){
            *h=*current;
            GPU(cudaMemcpyAsync(q+i,h,sizeof(Quote),cudaMemcpyHostToDevice));
            predict<true><<<1,32>>>(q,o,1,stop,i);
            GPU(cudaGetLastError());
            GPU(cudaMemcpyAsync(r,o,sizeof(Reply),cudaMemcpyDeviceToHost));
            GPU(cudaStreamSynchronize(0));
            return *r;
        });
    }
    cudaEvent_t start,end;
    GPU(cudaEventCreate(&start)); GPU(cudaEventCreate(&end));
    std::ifstream sets("build/path/sets.txt");
    std::string name;
    int count=0;
    while(sets>>name){
        auto input=read_rows<Quote>(name+".in");
        auto ref=read_rows<Reply>(name+".out");
        std::memcpy(h,input.data(),N*sizeof(Quote));
        GPU(cudaMemcpy(q,h,N*sizeof(Quote),cudaMemcpyHostToDevice));
        for(U n:{N,1u}){
            // Single: the 32 preceding valid packets are already resident.
            U base=n==1?32:0;
            auto submit=[&](){
                if(n==1) predict<true><<<1,32>>>(q,o,n,stop,base);
                else{
                    GPU(cudaMemsetAsync(stop,255,sizeof(U)));
                    validate<<<(n+127)/128,128>>>(q,n,stop);
                    predict<false><<<(n+3)/4,128>>>(q,o,n,stop,0);
                }
                GPU(cudaGetLastError());
            };
            submit();
            GPU(cudaMemcpy(r,o,n*sizeof(Reply),cudaMemcpyDeviceToHost));
            compare_rows(r,ref.data()+base,n);
            if(name=="fault") continue;
            std::vector<double> batch,rt;
            using T=std::chrono::steady_clock;
            for(int j=-3;j<31;++j){
                if(n==1) base=32u+U(j+3)*(N-33)/33;
                GPU(cudaEventRecord(start));
                for(int k=0;k<64;++k) submit();
                GPU(cudaEventRecord(end)); GPU(cudaEventSynchronize(end));
                float ms; GPU(cudaEventElapsedTime(&ms,start,end));
                if(j>=0) batch.push_back(ms*1000./64);
                auto t=T::now();
                GPU(cudaMemcpyAsync(q+base,h+base,n*sizeof(Quote),cudaMemcpyHostToDevice));
                submit();
                GPU(cudaMemcpyAsync(r,o,n*sizeof(Reply),cudaMemcpyDeviceToHost));
                GPU(cudaStreamSynchronize(0));
                double us=std::chrono::duration<double,std::micro>(T::now()-t).count();
                if(j>=0) rt.push_back(us);
                compare_rows(r,ref.data()+base,n);
            }
            printf("%s n=%u resident median %.3f us %.3f M/s, pinned roundtrip median %.3f us\n",
                name.c_str(),n,pct(batch,.5),n/pct(batch,.5),pct(rt,.5));
        }
        printf("PASS %s 4096 packets + one with resident history\n",name.c_str());
        ++count;
    }
    if(count<2) throw std::runtime_error("Missing datasets");
    GPU(cudaDeviceSynchronize());
    GPU(cudaEventDestroy(start)); GPU(cudaEventDestroy(end));
    GPU(cudaFree(q)); GPU(cudaFree(o)); GPU(cudaFree(stop)); GPU(cudaFreeHost(h)); GPU(cudaFreeHost(r));
    puts("PASS CUDA path");
    return 0;
}catch(const std::exception& e){fprintf(stderr,"%s\n",e.what());return 1;}
