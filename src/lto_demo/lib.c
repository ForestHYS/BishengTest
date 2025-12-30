#include "lib.h"

// 故意写成“可被内联/常量传播”受益的形式
int foo(int x) {
    return (x * 3 + 7) ^ 0x5a5a5a5a;
}
