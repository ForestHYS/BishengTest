#include <stdio.h>
#include <stdint.h>
#include "lib.h"

static uint32_t rng = 1;
static inline uint32_t xorshift32(void){
    uint32_t x = rng;
    x ^= x << 13; x ^= x >> 17; x ^= x << 5;
    return rng = x;
}

int main(){
    const int N = 200000000; // 2C 机器上跑得足够久
    int acc = 0;
    for(int i=0;i<N;i++){
        acc += foo((int)xorshift32());
    }
    printf("%d\n", acc);
    return 0;
}
