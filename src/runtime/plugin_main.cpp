#include "plugins/code_plugins/script_worker.h"
#include <QByteArray>
int main(int argc, char **argv) {
    if (argc != 2 || QByteArray(argv[1]) != "--plugin-worker") return 2;
    return exagent::plugins::runPluginWorker(argc, argv);
}
