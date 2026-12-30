#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#endif
#define LUTBOOK_SHARED
#include "../cpp/benchmark.cpp"
#include "common.h"
#include "net/server.h"
// One ordered instrument, one worker. The ring is valid after 32 quotes.
struct State {
    U n=0;
    bool fault=false;
    I totals[32]{},prefix=0;
    short history[32]{};
    template<Fn score> NOINLINE Reply step(const Quote* q){
        U i=n++;
        if(fault || bad(*q,i,i?q[-1].t:0)) { fault=true; return order(*q,0,5); }
        if(i) prefix+=flow(*q,q[-1]);
        U k=i&31;
        totals[k]=prefix;
        history[k]=imb(*q);
        if(i<32) return order(*q,0,4);
        alignas(32) short x[16];
        U a=(i-4)&31,b=(i-16)&31;
        features(x,*q,q[-1],q[-4],q[-16],q[-32],history[k],history[a],history[b],
                 prefix-totals[a],prefix-totals[b]);
        return order(*q,score(x));
    }
};
template<Fn score> void run(string name,const vector<Quote>& q,const vector<Reply>& ref,double factor,bool perf){
    vector<Reply> output(N);
    vector<double> times,passes;
    for(int p=-2;p<(perf?31:0);p++){
        State s{};
        auto a=tick();
        for(U j=0;j<N;j++) output[j]=s.step<score>(&q[j]);
        auto b=tick();
        compare_rows(output.data(),ref.data(),N);
        if(p>=0) passes.push_back((b-a)*factor/N);
    }
    cout<<"PASS "<<name<<" 4096 packets";
    if(perf){
        times.reserve((N-32)*16);
        for(int p=0;p<16;p++){
            State s{};
            for(U j=0;j<N;j++){
                auto a=tick();
                output[j]=s.step<score>(&q[j]);
                auto b=tick();
                if(j>=32)times.push_back((b-a)*factor);
            }
            compare_rows(output.data(),ref.data(),N);
        }
        cout<<" | median stream M/s "<<1000/pct(passes,.5)<<" | raw single median/p99 ns "
            <<pct(times,.5)<<" / "<<pct(times,.99);
    }
    cout<<endl;
}
int main(int argc,char** argv)try{
    int core=argc>1?stoi(argv[1]):-1;
    pin(core);
    if(argc>2){
        State s{};
        return serve(string(argv[2])=="loop",[&](){s=State{};},
            [&](Quote* q,U){return s.step<indexed>(q);});
    }
    double f=calibrate();
    vector<double> ticks;
    for(int i=0;i<8192;i++) {auto a=tick();auto b=tick();ticks.push_back((b-a)*f);}
    cout<<fixed<<setprecision(3)<<"CPU "<<core<<" TSC ticks/ns "<<1/f<<" timer median ns "<<pct(ticks,.5)<<endl;
    ifstream sets("build/path/sets.txt");
    string name;
    int count=0;
    while(sets>>name){
        auto q=read_rows<Quote>(name+".in");
        auto r=read_rows<Reply>(name+".out");
        bool perf=name!="fault";
        run<indexed>(name+" Indexed32",q,r,f,perf);
        run<simd>(name+" AVX2",q,r,f,perf);
        run<gathered>(name+" Gather32",q,r,f,perf);
        count++;
    }
    if(count<2) throw runtime_error("Missing datasets");
    cout<<"PASS CPU path"<<endl;
    return 0;
}catch(const exception& e){cerr<<e.what()<<endl;return 1;}
