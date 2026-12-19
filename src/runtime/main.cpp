#include "entry.h"
#include <cstdio>

int main(int argc, char **argv)
{
    if (argc == 2 && QByteArray(argv[1]) == "--help") {
        std::puts("pini-runtime [--instance-profile UUID]\n"
                  "使用 pini list 发现命令。隔离实例请用 --endpoint 指定对应的 control.json。\n"
                  "安全退出请调用 pini automations.background.handoff。");
        return 0;
    }
    if (const auto result = exagent::runtime::dispatch(argc, argv)) return *result;
    return exagent::runtime::runLocal(argc, argv);
}
