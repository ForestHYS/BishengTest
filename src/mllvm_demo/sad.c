#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>

static inline int iabs(int x){ return x < 0 ? -x : x; }

int main(){
    const int N = 1<<26; // 67M，保证足够耗时
    int8_t *a = aligned_alloc(64, N);
    int8_t *b = aligned_alloc(64, N);
    if(!a || !b) return 1;

    for(int i=0;i<N;i++){
        a[i] = (int8_t)(i*17);
        b[i] = (int8_t)(i*31);
    }

    long long sum = 0;
    for(int i=0;i<N;i++){
        sum += iabs((int)a[i] - (int)b[i]);
    }

    printf("%lld\n", sum);
    free(a); free(b);
    return 0;
}
