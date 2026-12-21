#include "metal_renderer.h"
#include "model.h"
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#include <QCoreApplication>
#include <QDebug>
#include <QFile>
#import <QuartzCore/CAMetalLayer.h>

// 角色只接受手势和快捷键。让 AppKit 跳过文本输入服务的首次激活，
// 鼠标和按键仍沿原生响应链交给父视图中的 Qt 窗口。
@interface PiniCommandView : NSView
@end

@implementation PiniCommandView
- (BOOL)acceptsFirstResponder { return YES; }
- (NSTextInputContext *)inputContext { return nil; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
@end

struct Renderer::Impl {
  CAMetalLayer *layer;
  id<MTLCommandQueue> queue;
  id<MTLRenderPipelineState> body, overlay, skin;
  id<MTLBuffer> vertices, morphs, indices;
  id<MTLTexture> depth, multisample;
  NSUInteger samples = 1;
  id<MTLDepthStencilState> depthTest, flat;
  id<MTLTexture> labels;
  qint64 labelKey = 0;
};
Renderer::~Renderer() { delete impl; }
bool Renderer::init(QWindow &window) {
  auto *view = (__bridge NSView *)(void *)window.winId();
  auto device = MTLCreateSystemDefaultDevice();
  if (!device || !view) {
    qWarning() << "无可用的 Metal 设备或 Qt 视图";
    return false;
  }
  // Qt 管理根图层。独立 Metal 子层只负责绘制，保留窗口原有事件与缩放行为。
  view.wantsLayer = YES;
  if (!view.layer)
    return false;
  impl = new Impl{};
  auto &r = *impl;
  // 仅限独立角色窗口，不改变桌面会话输入框，也不主动激活窗口。
  PiniCommandView *keys = [[PiniCommandView alloc] initWithFrame:view.bounds];
  keys.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  [view addSubview:keys];
  [view.window makeFirstResponder:keys];
  r.layer = [CAMetalLayer layer];
  r.layer.frame = view.layer.bounds;
  r.layer.autoresizingMask = kCALayerWidthSizable | kCALayerHeightSizable;
  [view.layer addSublayer:r.layer];
  r.layer.device = device;
  r.layer.opaque = NO;
  r.layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
  view.window.opaque = NO;
  view.window.backgroundColor = NSColor.clearColor;
  view.window.hasShadow = NO;
  r.queue = [device newCommandQueue];
  QFile src(":/scene/actor.metal");
  if (!src.open(QFile::ReadOnly))
    return false;
  NSError *error = nil;
  auto lib =
      [device newLibraryWithSource:QString::fromUtf8(src.readAll()).toNSString()
                           options:nil
                             error:&error];
  if (!lib) {
    qWarning() << "角色着色器加载失败"
               << QString::fromNSString(error.localizedDescription);
    return false;
  }
  auto descriptor = [MTLRenderPipelineDescriptor new];
  // 小窗口耳尖和指缘优先使用四倍采样，设备不支持时沿用单采样。
  r.samples = [device supportsTextureSampleCount:4] ? 4 : 1;
  descriptor.rasterSampleCount = r.samples;
  descriptor.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float;
  descriptor.vertexFunction = [lib newFunctionWithName:@"avatarVertex"];
  auto attachment = descriptor.colorAttachments[0];
  attachment.pixelFormat = r.layer.pixelFormat;
  attachment.blendingEnabled = YES;
  attachment.sourceRGBBlendFactor = MTLBlendFactorSourceAlpha;
  attachment.sourceAlphaBlendFactor = MTLBlendFactorOne;
  attachment.destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
  attachment.destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
  descriptor.fragmentFunction = [lib newFunctionWithName:@"character"];
  r.body = [device newRenderPipelineStateWithDescriptor:descriptor
                                                  error:&error];
  descriptor.fragmentFunction = [lib newFunctionWithName:@"overlay"];
  r.overlay = [device newRenderPipelineStateWithDescriptor:descriptor
                                                     error:&error];
  descriptor.vertexFunction = [lib newFunctionWithName:@"skin"];
  descriptor.fragmentFunction = [lib newFunctionWithName:@"paint"];
  r.skin = [device newRenderPipelineStateWithDescriptor:descriptor
                                                  error:&error];
  auto state = [MTLDepthStencilDescriptor new];
  r.flat = [device newDepthStencilStateWithDescriptor:state];
  state.depthCompareFunction = MTLCompareFunctionLess;
  state.depthWriteEnabled = YES;
  r.depthTest = [device newDepthStencilStateWithDescriptor:state];
  QFile mesh(QCoreApplication::applicationDirPath() +
             "/../Resources/Pini.mesh");
  if (!mesh.open(QFile::ReadOnly) || mesh.size() != model::verticesBytes +
                                                        model::morphsBytes +
                                                        model::indicesBytes) {
    qWarning() << "角色网格缺失或版本不匹配";
    return false;
  }
  const auto data = mesh.readAll();
  this->mesh=data;
  if (data.size() != mesh.size())
    return false;
  const char *bytes = data.constData();
  r.vertices = [device newBufferWithBytes:bytes
                                   length:model::verticesBytes
                                  options:MTLResourceStorageModeShared];
  r.morphs = [device newBufferWithBytes:bytes + model::verticesBytes
                                 length:model::morphsBytes
                                options:MTLResourceStorageModeShared];
  r.indices = [device
      newBufferWithBytes:bytes + model::verticesBytes + model::morphsBytes
                  length:model::indicesBytes
                 options:MTLResourceStorageModeShared];
  return r.queue && r.body && r.overlay && r.skin && r.vertices && r.morphs &&
         r.indices && r.flat && r.depthTest;
}
bool Renderer::draw(const QImage &image,
                    const avatar::Frame &actor, float opacity) {
  @autoreleasepool {
    auto &r = *impl;
    // 文字仅在状态、比例或窗口发生变化时上传，动画帧只更新关节数据。
    if (r.labelKey != image.cacheKey()) {
      auto desc = [MTLTextureDescriptor
          texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
                                       width:image.width()
                                      height:image.height()
                                   mipmapped:NO];
      r.labels = [r.layer.device newTextureWithDescriptor:desc];
      if (!r.labels)
        return false;
      [r.labels
          replaceRegion:MTLRegionMake2D(0, 0, image.width(), image.height())
            mipmapLevel:0
              withBytes:image.constBits()
            bytesPerRow:image.bytesPerLine()];
      r.labelKey = image.cacheKey();
    }

    CGSize size = CGSizeMake(image.width(), image.height());
    if (!CGSizeEqualToSize(size, r.layer.drawableSize))
      r.layer.drawableSize = size;
    if (!r.depth || r.depth.width != size.width ||
        r.depth.height != size.height) {
      auto depth = [MTLTextureDescriptor
          texture2DDescriptorWithPixelFormat:MTLPixelFormatDepth32Float
                                       width:size.width
                                      height:size.height
                                   mipmapped:NO];
      depth.storageMode = MTLStorageModePrivate;
      depth.usage = MTLTextureUsageRenderTarget;
      if (r.samples > 1) {
        depth.textureType = MTLTextureType2DMultisample;
        depth.sampleCount = r.samples;
      }
      auto z = [r.layer.device newTextureWithDescriptor:depth];
      // 换屏时只有颜色和深度附件都分配成功才一起替换。
      id<MTLTexture> color = nil;
      if (r.samples > 1) {
        depth.pixelFormat = r.layer.pixelFormat;
        color = [r.layer.device newTextureWithDescriptor:depth];
      }
      if (!z || (r.samples > 1 && !color))
        return false;
      r.depth = z;
      r.multisample = color;
    }
    auto surface = [r.layer nextDrawable];
    if (!surface)
      return false;
    auto cmd = [r.queue commandBuffer];
    auto pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.depthAttachment.texture = r.depth;
    pass.depthAttachment.loadAction = MTLLoadActionClear;
    pass.depthAttachment.clearDepth = 1;
    pass.depthAttachment.storeAction = MTLStoreActionDontCare;
    auto target = pass.colorAttachments[0];
    target.texture = r.samples > 1 ? r.multisample : surface.texture;
    if (r.samples > 1)
      target.resolveTexture = surface.texture;
    target.loadAction = MTLLoadActionClear;
    target.clearColor = MTLClearColorMake(0, 0, 0, 0);
    target.storeAction =
        r.samples > 1 ? MTLStoreActionMultisampleResolve : MTLStoreActionStore;
    auto draw = [cmd renderCommandEncoderWithDescriptor:pass];
    [draw setRenderPipelineState:r.body];
    [draw setViewport:MTLViewport{0, 0, size.width, size.height, 0, 1}];
    [draw setFragmentBytes:&actor length:sizeof(actor) atIndex:0];
    [draw drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    // 阴影、粒子在脚下，模型启用深度测试，最后叠加 Qt 文字。
    [draw setDepthStencilState:r.depthTest];
    [draw setRenderPipelineState:r.skin];
    [draw setVertexBuffer:r.vertices offset:0 atIndex:0];
    [draw setVertexBuffer:r.morphs offset:0 atIndex:1];
    [draw setVertexBytes:&actor length:sizeof(actor) atIndex:2];
    [draw drawIndexedPrimitives:MTLPrimitiveTypeTriangle
                     indexCount:model::indicesBytes / 4
                      indexType:MTLIndexTypeUInt32
                    indexBuffer:r.indices
              indexBufferOffset:0];
    if (opacity > 0 || actor.prop[0] || actor.prop[1]) {
      [draw setDepthStencilState:r.flat];
      [draw setFragmentBytes:&opacity length:sizeof(opacity) atIndex:1];
      [draw setRenderPipelineState:r.overlay];
      [draw setFragmentTexture:r.labels atIndex:0];
      [draw drawPrimitives:MTLPrimitiveTypeTriangle
               vertexStart:0
               vertexCount:3];
    }
    [draw endEncoding];
    [cmd presentDrawable:surface];
    [cmd commit];
    return true;
  }
}
