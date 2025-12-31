#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>

// 复杂的循环优化测试：测试编译器的多种循环优化能力
// 包括：嵌套循环、循环展开、循环融合/分布、循环外提条件判断等

int main() {
    const int N = 10000;      // 外层循环大小
    const int M = 1000;       // 内层循环大小
    const int SIZE = N * M;
    
    // 分配对齐的内存，便于向量化
    int *a = aligned_alloc(64, SIZE * sizeof(int));
    int *b = aligned_alloc(64, SIZE * sizeof(int));
    int *c = aligned_alloc(64, SIZE * sizeof(int));
    int *d = aligned_alloc(64, SIZE * sizeof(int));
    
    if (!a || !b || !c || !d) return 1;
    
    // 初始化数据
    for (int i = 0; i < SIZE; i++) {
        a[i] = i % 100;
        b[i] = (i * 7) % 100;
        c[i] = 0;
        d[i] = 0;
    }
    
    // ===== 测试1: 嵌套循环 + 循环展开 =====
    // 编译器应该能够对内层循环进行展开
    int sum1 = 0;
    for (int i = 0; i < N; i++) {
        for (int j = 0; j < M; j++) {
            int idx = i * M + j;
            sum1 += a[idx] * 3 + b[idx] * 5;
        }
    }
    
    // ===== 测试2: Loop Fusion 候选 =====
    // 两个独立的循环，编译器可能尝试融合它们
    for (int i = 0; i < SIZE; i++) {
        c[i] = a[i] * 2 + 7;
    }
    for (int i = 0; i < SIZE; i++) {
        d[i] = b[i] * 3 - 5;
    }
    
    // ===== 测试3: Loop Distribution 候选 =====
    // 一个循环包含多个独立操作，编译器可能拆分成多个循环
    int sum2 = 0;
    int prod = 1;
    for (int i = 0; i < SIZE; i++) {
        sum2 += c[i];      // 独立的累加操作
        prod *= (d[i] + 1) % 100;  // 独立的乘法操作（避免溢出）
    }
    
    // ===== 测试4: Loop Unswitch 候选 =====
    // 循环内有条件判断，编译器应该将条件提到循环外
    int sum3 = 0;
    int threshold = 50;
    for (int i = 0; i < SIZE; i++) {
        if (a[i] > threshold) {  // 这个条件判断应该被外提
            sum3 += a[i] * 2;
        } else {
            sum3 += a[i];
        }
    }
    
    // ===== 测试5: 复杂嵌套 + 条件 =====
    // 多层嵌套循环，包含条件判断和复杂计算
    int sum4 = 0;
    for (int i = 0; i < N; i++) {
        for (int j = 0; j < M; j++) {
            int idx = i * M + j;
            if (idx % 2 == 0) {
                sum4 += a[idx] * b[idx];
            } else {
                sum4 += a[idx] + b[idx];
            }
        }
    }
    
    // ===== 测试6: 循环展开 + 向量化候选 =====
    // 简单的数组操作，适合向量化和展开
    int sum5 = 0;
    for (int i = 0; i < SIZE; i++) {
        sum5 += a[i] * b[i] + c[i] - d[i];
    }
    
    // 计算校验和避免被优化掉
    long long checksum = (long long)sum1 + sum2 + sum3 + sum4 + sum5 + prod;
    
    printf("%lld\n", checksum);
    
    free(a); free(b); free(c); free(d);
    return 0;
}
