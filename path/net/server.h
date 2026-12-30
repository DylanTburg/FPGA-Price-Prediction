#pragma once
#ifdef _WIN32
#include <winsock2.h>
#pragma comment(lib,"Ws2_32.lib")
#else
#include <arpa/inet.h>
#include <unistd.h>
#endif
// One local, isolated tester. No remote destinations beyond the sender.
template<class Reset,class Score> int serve(bool loop,Reset clear,Score process){
#ifdef _WIN32
    WSADATA w;
    if(WSAStartup(MAKEWORD(2,2),&w)) throw std::runtime_error("WSAStartup");
    using Len=int;
#else
    using Len=socklen_t;
#endif
    auto fd=socket(AF_INET,SOCK_DGRAM,0);
    sockaddr_in addr{},peer{};
    addr.sin_family=AF_INET;addr.sin_port=htons(49001);
    addr.sin_addr.s_addr=htonl(loop?0x7f000001u:0xc0000202u);
    if(::bind(fd,reinterpret_cast<sockaddr*>(&addr),sizeof(addr))!=0)
        throw std::runtime_error("Cannot bind address on UDP 49001. Check adapter IP and other listeners.");
    std::vector<Quote> history(N);
    U n=0; bool poisoned=false;
    printf("Ready at %s UDP 49001, Ctrl+C to exit\n",loop?"127.0.0.1":"192.0.2.2");
    fflush(stdout);
    for(;;){
        char buf[65536];
        Len len=sizeof(peer);
        int got=int(recvfrom(fd,buf,sizeof(buf),0,reinterpret_cast<sockaddr*>(&peer),&len));
        if(got<0)throw std::runtime_error("UDP receive failed");
        if(got!=32 || peer.sin_addr.s_addr!=htonl(loop?0x7f000001u:0xc0000201u)) continue;
        Quote q;std::memcpy(&q,buf,sizeof(q));
        Reply r{};
        Quote reset{0x3052424c,0,0,0,0,0,0,0};
        if(!std::memcmp(&q,&reset,sizeof(q))){
            clear();n=0;poisoned=false;r.magic=0x3041424c;
        }else if(q.magic==0x3151424c){
            if(n>=N || poisoned) r=order(q,0,5);
            else{
                history[n]=q;
                r=process(history.data()+n,n);
                poisoned=(r.bits&255)==5;
                ++n;
            }
        }else continue;
        if(sendto(fd,reinterpret_cast<const char*>(&r),sizeof(r),0,reinterpret_cast<sockaddr*>(&peer),len)!=sizeof(r))
            throw std::runtime_error("UDP reply failed");
    }
}
