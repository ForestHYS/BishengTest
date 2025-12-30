#include <stdio.h>
#include <stdint.h>

static uint32_t rng = 1;
static inline uint32_t xorshift32(void){
    uint32_t x = rng;
    x ^= x << 13; x ^= x >> 17; x ^= x << 5;
    return rng = x;
}

__attribute__((noinline))
static int hot(int x){
    // 做点计算避免被优化没
    return (x * 33 + 7) ^ (x >> 3);
}

__attribute__((noinline))
static int cold(int x){
    // 冷路径更“重”，但很少走
    int s = 0;
    for(int i=0;i<40;i++) s = (s + (x ^ i)) * 7;
    return s;
}

int main(){
    const int N = 150000000;
    int acc = 0;
    for(int i=0;i<N;i++){
        uint32_t r = xorshift32();
        if ((r % 10) != 0) {         // 90% 热路径
            acc += hot((int)r);
        } else {
            acc += cold((int)r);
        }
    }
    printf("%d\n", acc);
    return 0;
}
