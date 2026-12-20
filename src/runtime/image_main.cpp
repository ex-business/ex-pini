#include <cstdio>
#include <QBuffer>
#include <QCoreApplication>
#include <QFile>
#include <QImageReader>
int main(int argc, char **argv) {
    QCoreApplication app(argc, argv);
    QFile input;
    if (!input.open(stdin, QIODevice::ReadOnly)) return 2;
    // 只解析上游已授权并限量读取的同一份字节，不能让图片进程重新按路径打开文件。
    auto bytes = input.read(8 * 1024 * 1024 + 1);
    if (bytes.isEmpty() || bytes.size() > 8 * 1024 * 1024) return 2;
    QBuffer buffer(&bytes);
    buffer.open(QIODevice::ReadOnly);
    QImageReader reader(&buffer);
    const auto format = reader.format().toLower();
    if (format != "png" && format != "jpeg" && format != "webp") return 3;
    const auto size = reader.size();
    if (!reader.canRead() || !size.isValid() || qint64(size.width()) * size.height() > 64000000)
        return 2;
    std::fputs(format.constData(), stdout);
    return 0;
}
