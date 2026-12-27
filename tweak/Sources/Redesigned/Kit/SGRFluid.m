#import <CoreImage/CoreImage.h>
#import <Metal/Metal.h>
#import <math.h>
#import <simd/simd.h>
#import "Core/SGCore.h"
#import "SGRFluid.h"
#import "SGRTokens.h"

NSNotificationName const SGRFluidSettingsDidChangeNotification = @"spotifyglass.redesign.fluidSettingsDidChange";

static const struct { __unsafe_unretained NSString *key; SGRFluidLimits limits; } kSetting[] = {
    {@"spotifyglass.redesign.fluid.speed", {25, 300, 25, 100}},
    {@"spotifyglass.redesign.fluid.warp", {0, 100, 5, 100}},
    {@"spotifyglass.redesign.fluid.blur", {2, 24, 1, 8}},
    {@"spotifyglass.redesign.fluid.saturation", {0, 250, 10, 150}},
    {@"spotifyglass.redesign.fluid.brightness", {40, 150, 5, 100}},
};

SGRFluidLimits SGRFluidLimitsOf(SGRFluidSetting setting) {
    return kSetting[setting].limits;
}

NSInteger SGRFluidValue(SGRFluidSetting setting) {
    SGRFluidLimits l = kSetting[setting].limits;
    return MIN(l.most, MAX(l.least, SGInt(kSetting[setting].key, l.standard)));
}

void SGRSetFluidValue(SGRFluidSetting setting, NSInteger value) {
    SGSetInt(kSetting[setting].key, value);
    [NSNotificationCenter.defaultCenter postNotificationName:SGRFluidSettingsDidChangeNotification object:nil];
}

void SGRResetFluidSettings(void) {
    for (NSInteger i = 0; i < SGRFluidSettingCount; i++) [NSUserDefaults.standardUserDefaults removeObjectForKey:kSetting[i].key];
    [NSNotificationCenter.defaultCenter postNotificationName:SGRFluidSettingsDidChangeNotification object:nil];
}

#pragma mark - Vexora PC trippy cover

typedef struct { CGFloat r, g, b, n, sat, hue, lum, score; } SGRFluidSwatch;
typedef struct { uint8_t r, g, b; } SGRFluidRGB;
typedef struct { CGFloat x, y, w; int tone; } SGRFluidSeed;

static CGFloat lumByte(CGFloat r, CGFloat g, CGFloat b) {
    return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

static CGFloat satByte(CGFloat r, CGFloat g, CGFloat b) {
    CGFloat mx = MAX(r, MAX(g, b)), mn = MIN(r, MIN(g, b));
    return mx < 1 ? 0 : (mx - mn) / mx;
}

static CGFloat hueDeg(CGFloat r, CGFloat g, CGFloat b) {
    CGFloat mx = MAX(r, MAX(g, b)), mn = MIN(r, MIN(g, b)), d = mx - mn;
    if (d < 0.0001) return 0;
    CGFloat h;
    if (mx == r) h = fmod((g - b) / d, 6);
    else if (mx == g) h = (b - r) / d + 2;
    else h = (r - g) / d + 4;
    h *= 60;
    return h < 0 ? h + 360 : h;
}

static CGFloat hueDistance(CGFloat a, CGFloat b) {
    CGFloat d = fabs(a - b);
    return MIN(d, 360 - d);
}

static uint32_t hash32(const void *bytes, size_t length) {
    const uint8_t *p = bytes;
    uint32_t h = 2166136261u;
    for (size_t i = 0; i < length; i++) {
        h ^= p[i];
        h *= 16777619u;
    }
    return h;
}

static uint32_t rngNext(uint32_t *state) {
    uint32_t s = *state + 0x6d2b79f5u;
    *state = s;
    uint32_t t = (s ^ (s >> 15)) * (s | 1u);
    t = (t + ((t ^ (t >> 7)) * (t | 61u))) ^ t;
    return t ^ (t >> 14);
}

static CGFloat rngUnit(uint32_t *state) {
    return (rngNext(state) >> 8) / 16777216.0;
}

static BOOL readImage(UIImage *image, int maxSide, uint8_t **outPixels, int *outW, int *outH) {
    CGImageRef source = image.CGImage;
    if (!source) return NO;
    int iw = (int)CGImageGetWidth(source), ih = (int)CGImageGetHeight(source);
    if (iw < 1 || ih < 1) return NO;
    int side = MIN(maxSide, MAX(iw, ih));
    CGFloat scale = (CGFloat)side / MAX(iw, ih);
    int w = MAX(1, (int)lround(iw * scale)), h = MAX(1, (int)lround(ih * scale));
    uint8_t *pixels = calloc((size_t)(w * h), 4);
    if (!pixels) return NO;
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(pixels, (size_t)w, (size_t)h, 8, (size_t)w * 4, space,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (!ctx) { free(pixels); return NO; }
    CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), source);
    CGContextRelease(ctx);
    *outPixels = pixels;
    *outW = w;
    *outH = h;
    return YES;
}

static NSArray<NSValue *> *clusterColors(const uint8_t *data, int w, int h, BOOL extremes, NSInteger *totalOut) {
    enum { Q = 12 };
    SGRFluidSwatch buckets[Q * Q * Q];
    memset(buckets, 0, sizeof(buckets));
    NSInteger total = 0;
    for (int i = 0; i < w * h; i++) {
        const uint8_t *p = data + i * 4;
        if (p[3] < 180) continue;
        CGFloat r = p[0], g = p[1], b = p[2];
        CGFloat mx = MAX(r, MAX(g, b)), mn = MIN(r, MIN(g, b));
        CGFloat lum = lumByte(r, g, b), sat = satByte(r, g, b);
        if (extremes) {
            if (mx < 42 || lum < 24) continue;
        } else {
            if (mx < 38 || lum < 20 || (lum < 28 && mx < 64)) continue;
            if (mn > 232 || (lum > 236 && sat < 0.12)) continue;
        }
        int ir = MIN(Q - 1, ((int)r * Q) >> 8);
        int ig = MIN(Q - 1, ((int)g * Q) >> 8);
        int ib = MIN(Q - 1, ((int)b * Q) >> 8);
        SGRFluidSwatch *bkt = &buckets[(ir * Q + ig) * Q + ib];
        bkt->r += r; bkt->g += g; bkt->b += b; bkt->sat += sat; bkt->n += 1;
        total++;
    }
    NSMutableArray<NSValue *> *merged = [NSMutableArray array];
    for (int ir = 0; ir < Q; ir++) {
        for (int ig = 0; ig < Q; ig++) {
            for (int ib = 0; ib < Q; ib++) {
                SGRFluidSwatch center = buckets[(ir * Q + ig) * Q + ib];
                if (center.n < 1) continue;
                SGRFluidSwatch sum = {0};
                for (int dr = -1; dr <= 1; dr++) {
                    for (int dg = -1; dg <= 1; dg++) {
                        for (int db = -1; db <= 1; db++) {
                            int jr = ir + dr, jg = ig + dg, jb = ib + db;
                            if (jr < 0 || jr >= Q || jg < 0 || jg >= Q || jb < 0 || jb >= Q) continue;
                            SGRFluidSwatch o = buckets[(jr * Q + jg) * Q + jb];
                            if (o.n < 1) continue;
                            sum.n += o.n; sum.r += o.r; sum.g += o.g; sum.b += o.b; sum.sat += o.sat;
                        }
                    }
                }
                if (sum.n < 1) continue;
                SGRFluidSwatch c = {0};
                c.n = sum.n;
                c.r = sum.r / sum.n;
                c.g = sum.g / sum.n;
                c.b = sum.b / sum.n;
                c.sat = sum.sat / sum.n;
                c.hue = hueDeg(c.r, c.g, c.b);
                c.lum = lumByte(c.r, c.g, c.b);
                c.score = c.n * (1 + c.sat * 1.35);
                [merged addObject:[NSValue valueWithBytes:&c objCType:@encode(SGRFluidSwatch)]];
            }
        }
    }
    [merged sortUsingComparator:^NSComparisonResult(NSValue *a, NSValue *b) {
        SGRFluidSwatch x, y;
        [a getValue:&x];
        [b getValue:&y];
        if (x.score != y.score) return x.score > y.score ? NSOrderedAscending : NSOrderedDescending;
        if (x.n != y.n) return x.n > y.n ? NSOrderedAscending : NSOrderedDescending;
        return x.sat > y.sat ? NSOrderedAscending : NSOrderedDescending;
    }];
    if (totalOut) *totalOut = total;
    return merged;
}

static SGRFluidRGB liftDark(SGRFluidSwatch c) {
    CGFloat lum = lumByte(c.r, c.g, c.b);
    CGFloat r = c.r, g = c.g, b = c.b;
    if (lum > 0 && lum < 64) {
        CGFloat maxCh = MAX(1, MAX(r, MAX(g, b)));
        CGFloat gain = MIN(64 / lum, 255 / maxCh);
        r = MIN(255, r * gain); g = MIN(255, g * gain); b = MIN(255, b * gain);
    }
    return (SGRFluidRGB){(uint8_t)lround(r), (uint8_t)lround(g), (uint8_t)lround(b)};
}

static BOOL findSecond(NSArray<NSValue *> *pool, SGRFluidSwatch colorA, NSInteger total,
                       CGFloat minShare, CGFloat minSat, CGFloat minHue, CGFloat minChroma, CGFloat minRgb,
                       BOOL allowGrey, SGRFluidSwatch *out) {
    SGRFluidSwatch best = {0};
    BOOL found = NO;
    CGFloat minCount = MAX(8, total * minShare);
    for (NSValue *value in pool) {
        SGRFluidSwatch c;
        [value getValue:&c];
        if (c.n < minCount || c.sat < minSat) continue;
        CGFloat dr = colorA.r - c.r, dg = colorA.g - c.g, db = colorA.b - c.b;
        if (hypot(hypot(dr, dg), db) < minRgb) continue;
        BOOL aChroma = colorA.sat >= 0.12, bChroma = c.sat >= 0.12;
        if (aChroma && bChroma) {
            if (minHue > 0 && hueDistance(colorA.hue, c.hue) < minHue) continue;
            if (minChroma > 0) {
                CGFloat am = (colorA.r + colorA.g + colorA.b) / 3, bm = (c.r + c.g + c.b) / 3;
                CGFloat ax = colorA.r - am, ay = colorA.g - am, az = colorA.b - am;
                CGFloat bx = c.r - bm, by = c.g - bm, bz = c.b - bm;
                CGFloat al = hypot(hypot(ax, ay), az), bl = hypot(hypot(bx, by), bz);
                CGFloat dist = (al < 0.0001 || bl < 0.0001) ? 2 : hypot(hypot(ax / al - bx / bl, ay / al - by / bl), az / al - bz / bl);
                if (dist < minChroma) continue;
            }
        } else if (!allowGrey) {
            continue;
        } else if (!aChroma && !bChroma) {
            continue;
        } else if (!bChroma && (c.lum < 34 || c.lum > 218)) {
            continue;
        }
        if (!found || c.score > best.score) { best = c; found = YES; }
    }
    if (found) *out = best;
    return found;
}

static void pickTwoColors(const uint8_t *data, int w, int h, SGRFluidRGB *a, SGRFluidRGB *b, BOOL *hasSecond) {
    NSInteger total = 0;
    NSArray<NSValue *> *chroma = clusterColors(data, w, h, NO, &total);
    NSArray<NSValue *> *fallback = chroma.count < 2 ? clusterColors(data, w, h, YES, &total) : nil;
    SGRFluidSwatch colorA = {0};
    BOOL haveA = NO;
    NSArray<NSValue *> *pool = chroma.count ? chroma : fallback;
    if (pool.count) {
        [pool[0] getValue:&colorA];
        haveA = YES;
        SGRFluidSwatch top;
        [pool[0] getValue:&top];
        for (NSUInteger i = 0; i < pool.count && i < 12; i++) {
            SGRFluidSwatch c;
            [pool[i] getValue:&c];
            if (c.n < top.n * 0.75) break;
            if (c.sat > colorA.sat + 0.08 || (c.sat >= colorA.sat - 0.02 && c.n > colorA.n)) colorA = c;
        }
    }
    if (!haveA) {
        *a = (SGRFluidRGB){210, 210, 210};
        *b = (SGRFluidRGB){0, 0, 0};
        *hasSecond = NO;
        return;
    }
    SGRFluidSwatch colorB = {0};
    BOOL found = findSecond(chroma, colorA, total, 0.004, 0.11, 32, 0.34, 46, NO, &colorB)
        || findSecond(chroma, colorA, total, 0.003, 0.09, 17, 0.22, 50, NO, &colorB)
        || findSecond(chroma, colorA, total, 0.004, 0.0, 0, 0.0, 56, YES, &colorB);
    *a = liftDark(colorA);
    if (!found) {
        *b = (SGRFluidRGB){0, 0, 0};
        *hasSecond = NO;
        return;
    }
    *b = liftDark(colorB);
    *hasSecond = YES;
}

static UIImage *trippyCover(UIImage *image) {
    uint8_t *sample = NULL;
    int sw = 0, sh = 0;
    if (!readImage(image, 192, &sample, &sw, &sh)) return image;
    SGRFluidRGB colorA, colorB;
    BOOL hasSecond = NO;
    pickTwoColors(sample, sw, sh, &colorA, &colorB, &hasSecond);
    free(sample);

    int w = 0, h = 0;
    uint8_t *src = NULL;
    if (!readImage(image, 256, &src, &w, &h)) return image;
    uint32_t seed = hash32(src, (size_t)(w * h * 4));
    if (!seed) seed = 1;

    enum { kCells = 16 };
    int tones[kCells];
    if (hasSecond) {
        int filled[] = {0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 1, 1, 2, 2, 2, 2};
        memcpy(tones, filled, sizeof(tones));
    } else {
        int filled[] = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2, 2, 2, 2, 2, 2};
        memcpy(tones, filled, sizeof(tones));
    }
    for (int attempt = 0; attempt < 8; attempt++) {
        for (int i = kCells - 1; i > 0; i--) {
            int j = (int)(rngUnit(&seed) * (i + 1));
            int tmp = tones[i]; tones[i] = tones[j]; tones[j] = tmp;
        }
        BOOL hasA = NO, hasK = NO, hasB = !hasSecond;
        int center[] = {5, 6, 9, 10};
        for (int i = 0; i < 4; i++) {
            if (tones[center[i]] == 0) hasA = YES;
            if (tones[center[i]] == 2) hasK = YES;
            if (tones[center[i]] == 1) hasB = YES;
        }
        if (hasA && hasK && hasB) break;
    }

    SGRFluidSeed seeds[kCells];
    for (int gy = 0; gy < 4; gy++) {
        for (int gx = 0; gx < 4; gx++) {
            int idx = gy * 4 + gx;
            seeds[idx] = (SGRFluidSeed){
                (gx + 0.16 + rngUnit(&seed) * 0.68) / 4.0,
                (gy + 0.16 + rngUnit(&seed) * 0.68) / 4.0,
                0.88 + rngUnit(&seed) * 0.24,
                tones[idx]
            };
        }
    }
    CGFloat ph1 = rngUnit(&seed) * (CGFloat)(M_PI * 2);
    CGFloat ph2 = rngUnit(&seed) * (CGFloat)(M_PI * 2);
    CGFloat ph3 = rngUnit(&seed) * (CGFloat)(M_PI * 2);
    CGFloat ph4 = rngUnit(&seed) * (CGFloat)(M_PI * 2);

    for (int y = 0; y < h; y++) {
        CGFloat ny = (CGFloat)y / h;
        for (int x = 0; x < w; x++) {
            CGFloat nx = (CGFloat)x / w;
            CGFloat wx = nx + 0.085 * sin(ny * 7.2 + ph1) + 0.045 * cos(nx * 5.8 - ny * 4.4 + ph2);
            CGFloat wy = ny + 0.085 * cos(nx * 6.9 + ph3) + 0.045 * sin(ny * 6.1 + nx * 4.2 + ph4);
            SGRFluidSeed best = seeds[0];
            CGFloat bestDist = 1e9;
            for (int s = 0; s < kCells; s++) {
                CGFloat dx = wx - seeds[s].x, dy = wy - seeds[s].y;
                CGFloat d = (dx * dx + dy * dy) * seeds[s].w;
                if (d < bestDist) { bestDist = d; best = seeds[s]; }
            }
            SGRFluidRGB rgb = best.tone == 0 ? colorA : (best.tone == 1 && hasSecond ? colorB : (SGRFluidRGB){0, 0, 0});
            uint8_t *p = src + (y * w + x) * 4;
            p[0] = rgb.r; p[1] = rgb.g; p[2] = rgb.b; p[3] = 255;
        }
    }

    CGFloat maxLum = MAX(lumByte(colorA.r, colorA.g, colorA.b), hasSecond ? lumByte(colorB.r, colorB.g, colorB.b) : 0);
    CGFloat brightFactor = MIN(1, MAX(0, (maxLum - 95) / 145));
    // Darker than the first phone pass so the wash sits behind the lyrics without glaring.
    CGFloat brightness = (0.76 - brightFactor * 0.10) * (SGRFluidValue(SGRFluidBrightness) / 100.0);
    CGFloat saturation = 1.28 * (SGRFluidValue(SGRFluidSaturation) / 150.0);
    // Desktop Trippy Cover blurs the two-color field before the warp; the lighter iOS pass left hard plastic blobs.
    CGFloat blurRatio = MAX(0.05, 0.095 - brightFactor * 0.025) * (SGRFluidValue(SGRFluidBlur) / 8.0);

    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(src, (size_t)w, (size_t)h, 8, (size_t)w * 4, space,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGImageRef raw = ctx ? CGBitmapContextCreateImage(ctx) : NULL;
    if (ctx) CGContextRelease(ctx);
    CGColorSpaceRelease(space);
    free(src);
    if (!raw) return image;

    CIImage *input = [CIImage imageWithCGImage:raw];
    CGImageRelease(raw);
    CGFloat radius = MAX(8, MAX(w, h) * blurRatio);
    CIImage *blurred = [[input imageByClampingToExtent] imageByApplyingFilter:@"CIGaussianBlur"
                                                      withInputParameters:@{kCIInputRadiusKey: @(radius)}];
    CIImage *colored = [blurred imageByApplyingFilter:@"CIColorControls" withInputParameters:@{
        kCIInputSaturationKey: @(saturation),
        kCIInputBrightnessKey: @((brightness - 1) * 0.45)
    }];
    static CIContext *ci;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ ci = [CIContext contextWithOptions:nil]; });
    CGImageRef out = [ci createCGImage:colored fromRect:input.extent];
    UIImage *result = out ? [UIImage imageWithCGImage:out] : image;
    if (out) CGImageRelease(out);
    return result;
}

#pragma mark - Metal fluid warp

typedef struct {
    vector_float2 resolution;
    vector_float2 imageSize;
    float time;
    float warp;
} SGRFluidUniforms;

static NSString *const kFluidShader =
    @"#include <metal_stdlib>\n"
    "using namespace metal;\n"
    "struct VOut { float4 pos [[position]]; float2 uv; };\n"
    "struct Uniforms { float2 resolution; float2 imageSize; float time; float warp; };\n"
    "vertex VOut fluidVert(uint id [[vertex_id]]) {\n"
    "  float2 p[4] = { float2(-1,-1), float2(1,-1), float2(-1,1), float2(1,1) };\n"
    "  VOut o; o.pos = float4(p[id], 0, 1); o.uv = p[id] * 0.5 + 0.5; o.uv.y = 1.0 - o.uv.y; return o;\n"
    "}\n"
    "float2 mirrorUv(float2 u) { float2 m = u - 2.0 * floor(u / 2.0); return mix(m, 2.0 - m, step(float2(1.0), m)); }\n"
    "float2 fluidWarp(float2 p, float t, float warp) {\n"
    "  float2 drift = float2(sin(t*0.24+sin(t*0.10)*1.2)*0.15+cos(t*0.14)*0.06, cos(t*0.20+sin(t*0.12)*1.1)*0.14+sin(t*0.16)*0.06);\n"
    "  float2 w1 = float2(sin((p.y*1.25+t*0.14)*6.2831853+cos(p.x*1.6-t*0.11)*1.5), cos((p.x*1.2-t*0.12)*6.2831853+sin(p.y*1.5+t*0.13)*1.5));\n"
    "  float2 p1 = p + w1 * 0.175 * warp;\n"
    "  float2 w2 = float2(sin((p1.y*2.0-p1.x*1.1+t*0.09)*6.2831853), cos((p1.x*1.9+p1.y*1.2-t*0.10)*6.2831853));\n"
    "  return (drift + w1 * 0.175 + w2 * 0.105) * warp;\n"
    "}\n"
    "fragment float4 fluidFrag(VOut in [[stage_in]], texture2d<float> image [[texture(0)]], constant Uniforms &u [[buffer(0)]]) {\n"
    "  constexpr sampler s(address::clamp_to_edge, filter::linear);\n"
    "  float t = u.time; float viewAspect = u.resolution.x / max(u.resolution.y, 1.0);\n"
    "  float2 p = in.uv;\n"
    "  float imageAspect = u.imageSize.x / max(u.imageSize.y, 1.0);\n"
    "  if (imageAspect > viewAspect) p.x = (p.x - 0.5) * (viewAspect / imageAspect) + 0.5;\n"
    "  else p.y = (p.y - 0.5) * (imageAspect / viewAspect) + 0.5;\n"
    "  float zoom = 1.28 + 0.11 * sin(t * 0.22 + sin(t * 0.09) * 0.9);\n"
    "  p = (p - 0.5) / zoom + 0.5;\n"
    "  float spinAng = t * 0.15 + 0.18 * sin(t * 0.11);\n"
    "  float cs = cos(spinAng), sn = sin(spinAng);\n"
    "  float2 pc = p - 0.5; p = float2(pc.x * cs - pc.y * sn, pc.x * sn + pc.y * cs) + 0.5;\n"
    "  float2 flowA = fluidWarp(p, t, u.warp);\n"
    "  float2 flowB = fluidWarp(float2(p.y, p.x) + 0.35, t * 0.85 + 3.2, u.warp);\n"
    "  float2 uvA = mirrorUv(p + flowA);\n"
    "  float2 uvB = mirrorUv(float2(1.0 - p.y, 1.0 - p.x) + flowB * 1.15 + float2(0.32, 0.21));\n"
    "  float3 col = mix(image.sample(s, uvA).rgb, image.sample(s, uvB).rgb, 0.40) * 0.86;\n"
    "  return float4(clamp(col, 0.0, 1.0), 1.0);\n"
    "}\n";

@interface SGRFluidLayer ()
- (void)tick:(CADisplayLink *)link;
@end

@interface SGRFluidTicker : NSObject
@property (nonatomic, weak) SGRFluidLayer *layer;
@end

@implementation SGRFluidLayer {
    CALayer *_fallback;
    id<MTLDevice> _device;
    id<MTLCommandQueue> _queue;
    id<MTLRenderPipelineState> _pipeline;
    id<MTLTexture> _texture;
    id<MTLTexture> _target;
    UIImage *_source;
    NSUInteger _generation;
    BOOL _moving;
    CFTimeInterval _phase, _lastTick;
    CADisplayLink *_link;
    SGRFluidTicker *_ticker;
    CGSize _imageSize;
    NSUInteger _targetW, _targetH;
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    self.masksToBounds = YES;
    self.backgroundColor = UIColor.blackColor.CGColor;
    self.contentsGravity = kCAGravityResizeAspectFill;
    _fallback = [CALayer layer];
    _fallback.contentsGravity = kCAGravityResizeAspectFill;
    [self addSublayer:_fallback];
    [self setupMetal];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(settingsChanged)
        name:SGRFluidSettingsDidChangeNotification object:nil];
    return self;
}

- (void)dealloc {
    [_link invalidate];
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)setupMetal {
    _device = MTLCreateSystemDefaultDevice();
    if (!_device) return;
    NSError *error = nil;
    id<MTLLibrary> library = [_device newLibraryWithSource:kFluidShader options:nil error:&error];
    if (!library) return;
    MTLRenderPipelineDescriptor *desc = [MTLRenderPipelineDescriptor new];
    desc.vertexFunction = [library newFunctionWithName:@"fluidVert"];
    desc.fragmentFunction = [library newFunctionWithName:@"fluidFrag"];
    desc.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
    _pipeline = [_device newRenderPipelineStateWithDescriptor:desc error:&error];
    if (!_pipeline) return;
    _queue = [_device newCommandQueue];
}

- (void)settingsChanged {
    UIImage *source = _source;
    _source = nil;
    [self setArtwork:source animated:NO];
}

- (BOOL)moving {
    return _moving;
}

- (void)setVisibleRect:(CGRect)rect {
    if (CGRectEqualToRect(rect, _visibleRect)) return;
    _visibleRect = rect;
    [self setNeedsLayout];
}

- (void)layoutSublayers {
    [super layoutSublayers];
    CGRect bounds = self.bounds;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _fallback.frame = bounds;
    [CATransaction commit];
    [self drawFrame];
}

- (void)setArtwork:(UIImage *)image animated:(BOOL)animated {
    (void)animated;
    if (!image || image == _source) return;
    _source = image;
    NSUInteger generation = ++_generation;
    __weak SGRFluidLayer *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        UIImage *trippy = trippyCover(image);
        dispatch_async(dispatch_get_main_queue(), ^{
            SGRFluidLayer *layer = weakSelf;
            if (!trippy || !layer || generation != layer->_generation) return;
            [layer show:trippy];
        });
    });
}

- (void)show:(UIImage *)image {
    _fallback.contents = (__bridge id)image.CGImage;
    _fallback.hidden = NO;
    _imageSize = image.size;
    if (!_device || !image.CGImage) return;
    CGImageRef cg = image.CGImage;
    size_t w = CGImageGetWidth(cg), h = CGImageGetHeight(cg);
    if (w < 1 || h < 1) return;
    uint8_t *pixels = calloc(w * h, 4);
    if (!pixels) return;
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(pixels, w, h, 8, w * 4, space,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (!ctx) { free(pixels); return; }
    CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), cg);
    CGContextRelease(ctx);
    MTLTextureDescriptor *desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
                                                                                 width:w height:h mipmapped:NO];
    desc.usage = MTLTextureUsageShaderRead;
    _texture = [_device newTextureWithDescriptor:desc];
    [_texture replaceRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0 withBytes:pixels bytesPerRow:w * 4];
    free(pixels);
    [self drawFrame];
}

- (void)setMoving:(BOOL)moving {
    if (moving == _moving) return;
    _moving = moving;
    if (moving) [self start];
    else [self stop];
}

- (void)start {
    if (_link) return;
    _lastTick = CACurrentMediaTime();
    if (!_ticker) {
        _ticker = [SGRFluidTicker new];
        _ticker.layer = self;
    }
    _link = [CADisplayLink displayLinkWithTarget:_ticker selector:@selector(tick:)];
    _link.preferredFramesPerSecond = 30;
    [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}

- (void)stop {
    [_link invalidate];
    _link = nil;
    [self drawFrame];
}

- (void)tick:(CADisplayLink *)link {
    (void)link;
    CFTimeInterval now = CACurrentMediaTime();
    CFTimeInterval dt = _lastTick > 0 ? MIN(0.08, MAX(0, now - _lastTick)) : 0;
    _lastTick = now;
    CGFloat speed = 0.5801 * (SGRFluidValue(SGRFluidSpeed) / 100.0);
    _phase += dt * speed;
    [self drawFrame];
}

- (void)drawFrame {
    if (!_pipeline || !_texture || !_queue || !_device) return;
    CGRect bounds = self.bounds;
    if (bounds.size.width < 2 || bounds.size.height < 2) return;
    CGFloat scale = self.contentsScale > 0 ? self.contentsScale : UIScreen.mainScreen.scale;
    NSUInteger w = (NSUInteger)MAX(2, lround(bounds.size.width * scale * 0.5));
    NSUInteger h = (NSUInteger)MAX(2, lround(bounds.size.height * scale * 0.5));
    NSUInteger longer = MAX(w, h);
    if (longer > 720) {
        CGFloat shrink = 720.0 / longer;
        w = MAX(2, (NSUInteger)lround(w * shrink));
        h = MAX(2, (NSUInteger)lround(h * shrink));
    }
    if (!_target || _targetW != w || _targetH != h) {
        MTLTextureDescriptor *desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                     width:w height:h mipmapped:NO];
        desc.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
        desc.storageMode = MTLStorageModeShared;
        _target = [_device newTextureWithDescriptor:desc];
        _targetW = w;
        _targetH = h;
    }
    if (!_target) return;
    SGRFluidUniforms u = {
        .resolution = {(float)w, (float)h},
        .imageSize = {(float)MAX(_imageSize.width, 1), (float)MAX(_imageSize.height, 1)},
        .time = (float)_phase,
        .warp = (float)(SGRFluidValue(SGRFluidWarp) / 100.0),
    };
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = _target;
    pass.colorAttachments[0].loadAction = MTLLoadActionClear;
    pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);
    id<MTLCommandBuffer> cmd = [_queue commandBuffer];
    id<MTLRenderCommandEncoder> enc = [cmd renderCommandEncoderWithDescriptor:pass];
    [enc setRenderPipelineState:_pipeline];
    [enc setFragmentTexture:_texture atIndex:0];
    [enc setFragmentBytes:&u length:sizeof(u) atIndex:0];
    [enc drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
    [enc endEncoding];
    [cmd commit];
    [cmd waitUntilCompleted];
    size_t bytesPerRow = w * 4;
    uint8_t *pixels = malloc(bytesPerRow * h);
    if (!pixels) return;
    [_target getBytes:pixels bytesPerRow:bytesPerRow fromRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0];
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(pixels, w, h, 8, bytesPerRow, space,
                                             kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst);
    CGColorSpaceRelease(space);
    CGImageRef image = ctx ? CGBitmapContextCreateImage(ctx) : NULL;
    if (ctx) CGContextRelease(ctx);
    free(pixels);
    if (!image) return;
    // Soften the warped frame so the moving field reads as a blur, not a smooth plastic sheet.
    CIImage *frame = [CIImage imageWithCGImage:image];
    CGImageRelease(image);
    CGFloat frameRadius = MAX(6, MAX(w, h) * 0.028);
    CIImage *soft = [[frame imageByClampingToExtent] imageByApplyingFilter:@"CIGaussianBlur"
                                                     withInputParameters:@{kCIInputRadiusKey: @(frameRadius)}];
    static CIContext *ci;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ ci = [CIContext contextWithOptions:@{kCIContextUseSoftwareRenderer: @NO}]; });
    CIImage *dimmed = [soft imageByApplyingFilter:@"CIColorControls" withInputParameters:@{
        kCIInputBrightnessKey: @(-0.06)
    }];
    CGImageRef blurred = [ci createCGImage:dimmed fromRect:frame.extent];
    if (!blurred) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.contents = (__bridge id)blurred;
    _fallback.hidden = YES;
    [CATransaction commit];
    CGImageRelease(blurred);
}

@end

@implementation SGRFluidTicker
- (void)tick:(CADisplayLink *)link {
    [self.layer tick:link];
}
@end
