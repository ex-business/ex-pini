#pragma once
#include <ImageIO/ImageIO.h>
#include <QByteArray>

namespace exagent::wallpaper {
// 最小化 Qt 发行包可能没有 qwebp。使用已链接的系统解码器，只接收单帧图片。
inline QByteArray webpPreview(const QByteArray &bytes) {
    const auto input = CFDataCreateWithBytesNoCopy(nullptr,
        reinterpret_cast<const UInt8 *>(bytes.constData()), bytes.size(), kCFAllocatorNull);
    if (!input) return {};
    const auto source = CGImageSourceCreateWithData(input, nullptr);
    CFRelease(input);
    if (!source) return {};
    QByteArray png;
    const auto info = CGImageSourceGetCount(source) == 1
        ? CGImageSourceCopyPropertiesAtIndex(source, 0, nullptr) : nullptr;
    if (info) {
        auto dimension = [info](CFStringRef key) {
            const auto value = static_cast<CFNumberRef>(CFDictionaryGetValue(info, key));
            int n = 0;
            return value && CFGetTypeID(value) == CFNumberGetTypeID()
                && CFNumberGetValue(value,kCFNumberIntType,&n) ? n : 0;
        };
        const int width = dimension(kCGImagePropertyPixelWidth);
        const int height = dimension(kCGImagePropertyPixelHeight);
        CFRelease(info);
        if (width > 0 && height > 0 && width <= 8192 && height <= 8192 && qint64(width)*height <= 34000000) {
            const auto options = CFDictionaryCreateMutable(nullptr,0,&kCFTypeDictionaryKeyCallBacks,&kCFTypeDictionaryValueCallBacks);
            const int limit = 2880;
            const auto bound = CFNumberCreate(nullptr,kCFNumberIntType,&limit);
            CFDictionarySetValue(options,kCGImageSourceThumbnailMaxPixelSize,bound);
            CFDictionarySetValue(options,kCGImageSourceCreateThumbnailFromImageAlways,kCFBooleanTrue);
            CFDictionarySetValue(options,kCGImageSourceCreateThumbnailWithTransform,kCFBooleanTrue);
            auto image = CGImageSourceCreateThumbnailAtIndex(source,0,options);
            CFRelease(options);
            CFRelease(bound);
            if (image) {
                auto data = CFDataCreateMutable(nullptr,0);
                auto output = CGImageDestinationCreateWithData(data,CFSTR("public.png"),1,nullptr);
                if (output) {
                    CGImageDestinationAddImage(output,image,nullptr);
                    if (CGImageDestinationFinalize(output))
                        png = QByteArray(reinterpret_cast<const char *>(CFDataGetBytePtr(data)),CFDataGetLength(data));
                    CFRelease(output);
                }
                CFRelease(data);
                CGImageRelease(image);
            }
        }
    }
    CFRelease(source);
    return png;
}
}
