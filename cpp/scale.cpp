// The single-core and multicore tests compile exactly the same kernels.
#define LUTBOOK_SHARED
#include "benchmark.cpp"
#include <thread>
#include <map>
static bool topology_known=true;

static vector<int> physical_cores() {
    vector<int> cpus;
#ifdef _WIN32
    if(GetActiveProcessorGroupCount()!=1) throw runtime_error("Requires one Windows processor group");
    DWORD_PTR allowed=0, system_mask=0;
    if(!GetProcessAffinityMask(GetCurrentProcess(),&allowed,&system_mask)) throw runtime_error("Process mask unavailable");
    DWORD bytes=0;
    GetLogicalProcessorInformation(nullptr,&bytes);
    if(!bytes) throw runtime_error("CPU topology unavailable");
    vector<SYSTEM_LOGICAL_PROCESSOR_INFORMATION> info(bytes/sizeof(SYSTEM_LOGICAL_PROCESSOR_INFORMATION));
    if(!GetLogicalProcessorInformation(info.data(),&bytes)) throw runtime_error("Topology query failed");
    for(const auto &r:info) if(r.Relationship==RelationProcessorCore){
        auto mask=r.ProcessorMask & allowed;
        if(!mask) continue;
        int i=0;
        while(!(mask & (DWORD_PTR(1)<<i))) ++i;
        if(mask & (DWORD_PTR(1)<<2)) i=2;
        cpus.push_back(i);
    }
#else
    cpu_set_t mask;
    if(sched_getaffinity(0,sizeof(mask),&mask)!=0) throw runtime_error("Affinity query failed");
    map<string,int> groups;
    for(int i=0;i<CPU_SETSIZE;i++) if(CPU_ISSET(i,&mask)){
        string group;
        ifstream topology("/sys/devices/system/cpu/cpu"+to_string(i)+"/topology/thread_siblings_list");
        if(!(topology>>group)){topology_known=false;group="logical-"+to_string(i);}
        if(!groups.count(group)||i==2) groups[group]=i;
    }
    for(auto &g:groups) cpus.push_back(g.second);
#endif
    if(cpus.empty()) throw runtime_error("No cores found");
    sort(cpus.begin(),cpus.end());
    auto p=find(cpus.begin(),cpus.end(),2);
    if(p!=cpus.end()) rotate(cpus.begin(),p,p+1);
    return cpus;
}

struct alignas(64) Worker {
    Clock::time_point start,stop;
    uint64_t check=0, warm=0;
    string error;
};
static constexpr int passes=512;
template<Fn kernel> static double sample(const vector<int>& cpus, int count, const vector<Row>& rows, uint64_t gold){
    vector<Worker> stat(count);
    vector<thread> workers;
    atomic<int> ready{0};
    atomic<bool> go{false};
    try {
        for(int i=0;i<count;++i) workers.emplace_back([&,i]{
            Worker &w=stat[i];
            vector<Row> local;
            try {
                pin(cpus[i]);
                local=rows;
                rotate(local.begin(),local.begin()+(i*rows.size()/count),local.end());
                for(int p=0;p<16;++p) for(auto &row:local) w.warm+=kernel(row.data());
            } catch(const exception& e){w.error=e.what();}
            ready.fetch_add(1);
            while(!go.load(memory_order_acquire)) _mm_pause();
            if(!w.error.empty()) return;
            uint64_t sum=0;
            w.start=Clock::now();
            for(int p=0;p<passes;++p) for(auto &row:local) sum+=kernel(row.data());
            atomic_signal_fence(memory_order_seq_cst);
            w.stop=Clock::now();
            w.check=sum;
        });
    } catch(...) {
        go.store(true);
        for(auto &t:workers)t.join();
        throw;
    }
    while(ready.load()!=count) this_thread::yield();
    auto start=Clock::now();
    go.store(true,memory_order_release);
    for(auto &t:workers)t.join();
    auto stop=start;
    for(auto &w:stat){
        if(!w.error.empty()) throw runtime_error(w.error);
        if(w.check!=gold*passes || w.warm!=gold*16) throw runtime_error("Worker checksum mismatch");
        stop=max(stop,w.stop);
    }
    return count*double(rows.size())*passes/chrono::duration<double>(stop-start).count()/1e6;
}

int main() try {
    auto cpus=physical_cores();
    cout<<(topology_known?"One logical processor per exposed core, in order":"SMOKE TEST ONLY. Unknown physical topology, logical processors");
    for(int cpu:cpus) cout<<" "<<cpu;
    cout<<endl;
    auto rows=load("generated/replay.mem");
    load("generated/stress.mem");
    uint64_t gold=0;
    for(auto &row:rows) gold+=scalar(row.data());
    vector<int> counts;
    for(int n:{1,2,4,6,8}) if(n<=int(cpus.size())) counts.push_back(n);
    if(cpus.size()<8 && int(cpus.size())!=counts.back()) counts.push_back(int(cpus.size()));
    // Also test all allowed logical processors on the 8-core Windows host.
#ifdef _WIN32
    if(cpus.size()==8) {
        DWORD_PTR allowed=0,system_mask=0;
        if(!GetProcessAffinityMask(GetCurrentProcess(),&allowed,&system_mask))
            throw runtime_error("Process mask unavailable");
        for(int cpu=0;cpu<int(sizeof(allowed)*8);cpu++)
            if((allowed & (DWORD_PTR(1)<<cpu)) && find(cpus.begin(),cpus.end(),cpu)==cpus.end())
                cpus.push_back(cpu);
        if(cpus.size()>8) {
            counts.push_back(int(cpus.size()));
            cout<<"Additional SMT trial, all allowed logical CPUs in order";
            for(int cpu:cpus)cout<<" "<<cpu;
            cout<<endl;
        }
    }
#endif
    using Test=double(*)(const vector<int>&,int,const vector<Row>&,uint64_t);
    const vector<pair<string,Test>> tests={{"avx2",sample<simd>},
                                          {"indexed32",sample<indexed>},
                                          {"gather32",sample<gathered>}};
    map<pair<string,int>,vector<double>> rates;
    cout<<passes*rows.size()<<" events per worker, five trials, M predictions/s"<<endl;
    cout<<fixed<<setprecision(3);
    for(int t=0;t<5;t++){
        for(size_t k=0;k<counts.size();k++){
            int n=counts[(k+t)%counts.size()];
            for(size_t j=0;j<tests.size();j++){
                auto &test=tests[(t+k+j)%tests.size()];
                auto rate=test.second(cpus,n,rows,gold);
                rates[{test.first,n}].push_back(rate);
                cout<<"trial "<<t+1<<" workers "<<n<<" "<<test.first<<" M/s "<<rate<<endl;
            }
        }
    }
    cout<<"kernel workers min_M/s median_M/s max_M/s vs_avx2_same_workers"<<endl;
    for(auto &entry:rates)sort(entry.second.begin(),entry.second.end());
    for(int n:counts)for(auto &test:tests) {
        auto &v=rates.at({test.first,n});
        cout<<setw(10)<<test.first<<setw(5)<<n<<setw(10)<<v.front()<<setw(13)<<v[2]<<setw(11)<<v.back()
            <<setw(11)<<v[2]/rates.at({"avx2",n})[2]<<endl;
    }
    cout<<"PASS all worker checksums. Independent hot streams, no I/O or feature computation."<<endl;
    return 0;
} catch(const exception& e){cerr<<"FAIL "<<e.what()<<endl;return 1;}
