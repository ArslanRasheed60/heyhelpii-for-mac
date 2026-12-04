/// The stage's shaders, compiled at run time because this machine's tools have no offline Metal compiler.
enum StageShaderSource {
    static let all = common + geometry + studio + illustrated + inkPass + overlay + bake

    private static let common = """
    #include <metal_stdlib>
    using namespace metal;

    struct MeshVertex { packed_float3 position; packed_float3 normal; float2 uv; };

    struct FrameBlock {
        float4x4 viewProjection;
        float4x4 lightViewProjection;
        float4 eye, key, keyColor, rim, rimColor, environment, shadow, ground, groundColor, occlusion, target;
        float4 viewForward, rayBase, rayStepX, rayStepY, grade, cutHatch;
    };

    struct PartBlock {
        float4x4 model;
        float4 normalColumn0, normalColumn1, normalColumn2;
        float4 color, emissive, surface, coat, flags, cut;
        float4 bands[16];
    };

    struct Varying {
        float4 position [[position]];
        float3 world;
        float3 normal;
        float2 uv;
    };

    static inline float3 encodeSRGB(float3 v) {
        v = max(v, 0.0);
        return select(pow(v, float3(0.41666)) * 1.055 - 0.055, v * 12.92, v <= 0.0031308);
    }

    static inline bool partIsCut(constant PartBlock &part) { return length_squared(part.cut.xyz) > 0.25; }

    static float3 baseColour(constant PartBlock &part, float2 uv) {
        float3 colour = part.color.rgb;
        int count = int(part.surface.w);
        if (count > 0 && part.flags.x > 0.5) {
            // `colors`: the ramp, t in uv.y.
            float at = clamp(uv.y, 0.0, 0.9999) * float(count - 1);
            int low = int(floor(at));
            colour *= mix(part.bands[min(low, 15)].rgb, part.bands[min(min(low + 1, count - 1), 15)].rgb, at - float(low));
        } else if (count > 0) {
            int band = clamp(int(floor((1.0 - uv.y) * float(count))), 0, count - 1);
            colour *= part.bands[min(band, 15)].rgb;
        }
        return colour;
    }

    """

    private static let geometry = """
    constant bool mayCut [[function_constant(0)]];

    vertex Varying part_vertex(uint index [[vertex_id]], const device MeshVertex *mesh [[buffer(0)]],
                               constant FrameBlock &frame [[buffer(1)]], constant PartBlock &part [[buffer(2)]]) {
        MeshVertex v = mesh[index];
        float4 world = part.model * float4(float3(v.position), 1.0);
        float3x3 turn = float3x3(part.normalColumn0.xyz, part.normalColumn1.xyz, part.normalColumn2.xyz);
        Varying out;
        out.position = frame.viewProjection * world;
        out.world = world.xyz;
        out.normal = turn * float3(v.normal);
        out.uv = v.uv;
        return out;
    }

    vertex Varying shadow_vertex(uint index [[vertex_id]], const device MeshVertex *mesh [[buffer(0)]],
                                 constant FrameBlock &frame [[buffer(1)]], constant PartBlock &part [[buffer(2)]]) {
        float4 world = part.model * float4(float3(mesh[index].position), 1.0);
        Varying out;
        out.position = frame.lightViewProjection * world;
        out.world = world.xyz;
        out.normal = float3(0.0);
        out.uv = float2(0.0);
        return out;
    }

    fragment void shadow_cut_fragment(Varying in [[stage_in]], constant PartBlock &part [[buffer(2)]]) {
        if (partIsCut(part) && dot(in.world, part.cut.xyz) > part.cut.w) discard_fragment();
    }

    fragment float distance_fragment(Varying in [[stage_in]], constant FrameBlock &frame [[buffer(1)]], constant PartBlock &part [[buffer(2)]]) {
        if (partIsCut(part) && dot(in.world, part.cut.xyz) > part.cut.w) discard_fragment();
        return dot(in.world - frame.eye.xyz, frame.viewForward.xyz);
    }

    fragment uint id_fragment(Varying in [[stage_in]], bool front [[front_facing]], constant PartBlock &part [[buffer(2)]],
                              constant uint &identifier [[buffer(3)]]) {
        if (partIsCut(part)) {
            if (dot(in.world, part.cut.xyz) > part.cut.w) discard_fragment();
            // The inside seen through a cut has its own id, so the pen goes round the cut face.
            if (!front && part.flags.z < 0.5) return identifier | 0x80000000u;
        }
        return identifier;
    }

    struct Fullscreen { float4 position [[position]]; };
    vertex Fullscreen fullscreen_vertex(uint index [[vertex_id]]) {
        Fullscreen out;
        out.position = float4(index == 1 ? 3.0 : -1.0, index == 2 ? 3.0 : -1.0, 0.0, 1.0);
        return out;
    }

    """

    private static let studio = """
    static float3 agx(float3 colour, float power, float saturation) {
        // Rec.2020 inset, log2 range, the published sigmoid, look step, outset.
        const float3x3 toWide = float3x3(float3(0.6274, 0.0691, 0.0164), float3(0.3293, 0.9195, 0.0880), float3(0.0433, 0.0113, 0.8956));
        const float3x3 fromWide = float3x3(float3(1.6605, -0.1246, -0.0182), float3(-0.5876, 1.1329, -0.1006), float3(-0.0728, -0.0083, 1.1187));
        const float3x3 inset = float3x3(float3(0.856627153315983, 0.137318972929847, 0.11189821299995),
                                        float3(0.0951212405381588, 0.761241990602591, 0.0767994186031903),
                                        float3(0.0482516061458583, 0.101439036467562, 0.811302368396859));
        const float3x3 outset = float3x3(float3(1.1271005818144368, -0.1413297634984383, -0.14132976349843826),
                                         float3(-0.11060664309660323, 1.157823702216272, -0.11060664309660294),
                                         float3(-0.016493938717834573, -0.016493938717834257, 1.2519364065950405));
        float3 x = inset * (toWide * colour);
        x = saturate((log2(max(x, 1e-10)) + 12.47393) / (4.026069 + 12.47393));
        float3 s = x * x, q = s * s;
        x = 15.5 * q * s - 40.14 * q * x + 31.96 * q - 6.868 * s * x + 0.4298 * s + 0.1191 * x - 0.00232;
        float luma = dot(x, float3(0.2126, 0.7152, 0.0722));
        x = pow(max(x, 0.0), float3(power));
        x = luma + saturation * (x - luma);
        x = pow(max(outset * x, 0.0), float3(2.2));
        return saturate(fromWide * x);
    }

    static float3 neutral(float3 c) {
        // Khronos PBR neutral, start 0.76, desaturation 0.15.
        const float start = 0.76, desaturation = 0.15;
        float low = min(c.r, min(c.g, c.b));
        float offset = low < 0.08 ? low - 6.25 * low * low : 0.04;
        c -= offset;
        float peak = max(c.r, max(c.g, c.b));
        if (peak < start) return c;
        float d = 1.0 - start;
        float compressed = 1.0 - d * d / (peak + d - start);
        c *= compressed / peak;
        float g = 1.0 - 1.0 / (desaturation * (peak - compressed) + 1.0);
        return mix(c, float3(compressed), g);
    }

    static float3 finish(float3 linear, float glowAmount, constant FrameBlock &frame) {
        float3 exposed = linear * frame.environment.w;
        float3 mapped = frame.grade.x > 0.5 ? agx(exposed, frame.grade.y, frame.grade.z) : neutral(exposed);
        if (glowAmount > 0.0) mapped = mix(mapped, min(linear, 1.0), saturate(glowAmount));
        return encodeSRGB(mapped);
    }

    static float3 specular(float3 L, float3 V, float3 N, float3 f0, float roughness) {
        float3 H = normalize(L + V);
        float nl = saturate(dot(N, L)), nv = saturate(dot(N, V)), nh = saturate(dot(N, H)), vh = saturate(dot(V, H));
        float a = roughness * roughness, a2 = a * a;
        float d = nh * nh * (a2 - 1.0) + 1.0;
        float D = a2 / (M_PI_F * d * d);
        float gv = nl * sqrt(a2 + (1.0 - a2) * nv * nv), gl = nv * sqrt(a2 + (1.0 - a2) * nl * nl);
        float G = 0.5 / max(gv + gl, 1e-5);
        float fresnel = exp2((-5.55473 * vh - 6.98316) * vh);
        return (f0 * (1.0 - fresnel) + fresnel) * D * G;
    }

    static float3 environmentBRDF(float3 f0, float roughness, float nv) {
        float4 r = roughness * float4(-1.0, -0.0275, -0.572, 0.022) + float4(1.0, 0.0425, 1.04, -0.04);
        float amount = min(r.x * r.x, exp2(-9.28 * nv)) * r.x + r.y;
        float2 ab = float2(-1.04, 1.04) * amount + r.zw;
        return f0 * ab.x + ab.y;
    }

    static inline float schlick04(float nv) { float m = 1.0 - nv; return 0.04 + 0.96 * m * m * m * m * m; }

    // A world direction in the studio's frame: the studio turns with the camera.
    static inline float3 intoStudio(float3 d, constant FrameBlock &frame) {
        float c = frame.environment.x, s = frame.environment.y;
        return float3(c * d.x - s * d.z, d.y, s * d.x + c * d.z);
    }

    constant float2 kDisk[12] = {
        float2(-0.326, -0.406), float2(-0.840, -0.074), float2(-0.696, 0.457), float2(-0.203, 0.621),
        float2(0.962, -0.195), float2(0.473, -0.480), float2(0.519, 0.767), float2(0.185, -0.893),
        float2(0.507, 0.064), float2(0.896, 0.412), float2(-0.322, -0.933), float2(-0.792, -0.598)
    };

    static float shadowVisibility(float3 world, float3 N, constant FrameBlock &frame, depth2d<float> map, sampler compare) {
        float3 toward = -normalize(float3(frame.lightViewProjection[0][2], frame.lightViewProjection[1][2], frame.lightViewProjection[2][2]));
        float facing = dot(N, toward);
        float3 lifted = world + N * frame.shadow.z * (1.0 + 4.0 * (1.0 - saturate(facing)));
        float4 clip = frame.lightViewProjection * float4(lifted, 1.0);
        float3 ndc = clip.xyz / clip.w;
        float2 uv = float2(ndc.x, -ndc.y) * 0.5 + 0.5;
        if (any(uv < 0.0) || any(uv > 1.0) || ndc.z > 1.0) return 1.0;
        float reference = ndc.z - frame.shadow.y, total = 0.0;
        // Softness multiplier 0.6 of shadow.w.
        float spread = frame.shadow.x * frame.shadow.w * 0.6;
        for (int i = 0; i < 12; i++) total += map.sample_compare(compare, uv + kDisk[i] * spread, reference);
        return mix(smoothstep(-0.35, 0.25, facing), total / 12.0, smoothstep(-0.2, 0.1, facing));
    }

    static float upsampleOcclusion(float2 pixel, float ownDepth, constant FrameBlock &frame, texture2d<float> blurred, texture2d<float> depths) {
        if (frame.occlusion.z < 0.5) return 1.0;
        float2 at = pixel * 0.5 - 0.5;
        int2 corner = int2(floor(at));
        float2 f = at - float2(corner);
        int2 limit = int2(blurred.get_width(), blurred.get_height()) - 1;
        float reach = max(frame.occlusion.x * 0.25, 1e-5), value = 0.0, weight = 0.0;
        for (int y = 0; y < 2; y++) {
            for (int x = 0; x < 2; x++) {
                uint2 p = uint2(clamp(corner + int2(x, y), int2(0), limit));
                float bilinear = (x == 0 ? 1.0 - f.x : f.x) * (y == 0 ? 1.0 - f.y : f.y);
                float d = depths.read(p).r;
                float w = bilinear * saturate(1.0 - abs(d - ownDepth) / reach);
                value += blurred.read(p).r * w;
                weight += w;
            }
        }
        return weight > 1e-4 ? value / weight : 1.0;
    }

    fragment float4 studio_fragment(Varying in [[stage_in]], bool front [[front_facing]],
                                    constant FrameBlock &frame [[buffer(1)]], constant PartBlock &part [[buffer(2)]],
                                    depth2d<float> shadowMap [[texture(0)]], texturecube<float> radiance [[texture(1)]],
                                    texturecube<float> irradiance [[texture(2)]], texture2d<float> blurred [[texture(3)]],
                                    texture2d<float> depths [[texture(4)]],
                                    sampler cubes [[sampler(0)]], sampler compare [[sampler(1)]]) {
        const bool glass = part.coat.w > 0.5;
        const bool translucent = glass || part.surface.z < 1.0;
        float3 toEye = frame.eye.xyz - in.world;
        float3 V = normalize(toEye);
        float ownDepth = dot(in.world - frame.eye.xyz, frame.viewForward.xyz);
        float ao = translucent ? 1.0 : upsampleOcclusion(in.position.xy, ownDepth, frame, blurred, depths);

        if (is_function_constant_defined(mayCut) && mayCut && partIsCut(part)) {
            float3 n = part.cut.xyz;
            if (dot(in.world, n) > part.cut.w) discard_fragment();
            if (!front && part.flags.z < 0.5) {
                float3 face = mix(part.color.rgb, float3(1.0), 0.22) * mix(0.82, 1.0, ao);
                float3 ray = -toEye;
                float along = (part.cut.w - dot(n, frame.eye.xyz)) / dot(n, ray);
                float3 point = frame.eye.xyz + ray * along;
                float3 across = abs(n.y) >= 0.95 ? cross(n, float3(1, 0, 0)) : cross(n, float3(0, 1, 0));
                across = normalize(across);
                float3 diagonal = (across - cross(n, across)) * M_SQRT1_2_F;
                float lines = dot(point, diagonal) / frame.cutHatch.x;
                float d = abs(fract(lines - 0.4) - 0.5);
                float s = 0.5 * fwidth(lines);
                float mark = 1.0 - smoothstep(0.1 - s, 0.1 + s, d);
                face *= mix(1.0, 0.72, mark);
                return float4(finish(face, 0.0, frame), 1.0);
            }
        }

        float3 N;
        if (part.flags.y > 0.5) {
            N = normalize(cross(dfdx(in.world), dfdy(in.world)));
            if (dot(N, V) < 0.0) N = -N;
        } else {
            N = normalize(in.normal);
            if (part.flags.z > 0.5 && !front) N = -N;
        }

        float3 base = baseColour(part, in.uv);
        float metal = part.surface.y;
        float3 variation = max(abs(dfdx(N)), abs(dfdy(N)));
        float rough = min(max(part.surface.x, 0.045) + max(variation.x, max(variation.y, variation.z)), 1.0);
        float3 diffuse = base * (1.0 - metal);
        float3 f0 = mix(float3(0.04), base, metal);
        float nv = saturate(dot(N, V));

        float vis = glass ? 1.0 : shadowVisibility(in.world, N, frame, shadowMap, compare);
        if (frame.rim.w > 1.5) return float4(float3(ao), 1.0);
        if (frame.rim.w > 0.5) return float4(float3(vis), 1.0);
        if (frame.occlusion.w > 0.5) return float4(float3(ownDepth / (frame.eye.w * length(toEye) + 1.0)), 1.0);

        float3 keyL = frame.key.xyz, rimL = frame.rim.xyz;
        float keyShade = mix(0.55, 1.0, vis) * mix(1.0, ao, 0.3);
        float keyNL = saturate(dot(N, keyL)), rimNL = saturate(dot(N, rimL));
        float3 colour = frame.keyColor.rgb * keyNL * keyShade * (diffuse / M_PI_F + specular(keyL, V, N, f0, rough));
        colour += frame.rimColor.rgb * rimNL * (diffuse / M_PI_F + specular(rimL, V, N, f0, rough));

        float strength = frame.environment.z;
        float3 reflected = intoStudio(reflect(-V, N), frame);
        float3 prefiltered = radiance.sample(cubes, reflected, level(rough * 6.0)).rgb;
        float3 ambient = irradiance.sample(cubes, intoStudio(N, frame)).rgb;
        float visFill = mix(0.6, 1.0, vis);
        float fill = visFill * mix(1.0, ao, 0.75);
        colour += strength * (ambient * diffuse * 0.72 * visFill * ao + prefiltered * environmentBRDF(f0, rough, nv) * fill);

        float sheen = part.coat.z;
        if (sheen > 0.0) {
            float m = 1.0 - nv;
            colour += sheen * mix(base, float3(1.0), 0.5) * (m * m * m) * 0.5 * strength;
        }

        float coat = part.coat.x;
        if (coat > 0.0) {
            float coatRough = max(part.coat.y, 0.045);
            float F = schlick04(nv);
            float3 top = frame.keyColor.rgb * keyNL * keyShade * specular(keyL, V, N, float3(0.04), coatRough);
            float3 coatPrefiltered = radiance.sample(cubes, reflected, level(coatRough * 6.0)).rgb;
            top += coatPrefiltered * environmentBRDF(float3(0.04), coatRough, nv) * strength * fill;
            colour = colour * (1.0 - coat * F) + coat * top;
        }

        float3 emissive = part.emissive.rgb;
        float glow = max(emissive.r, max(emissive.g, emissive.b));
        if (glow > 0.0) {
            float3 lamp = emissive / glow * min(glow, 0.9);
            colour = max(colour * (1.0 - saturate(glow)), lamp) + lamp * (nv * nv * nv) * 0.18;
        }

        float alpha = part.color.a * part.surface.z;
        if (glass) {
            float F = schlick04(nv);
            colour = mix(colour, prefiltered * strength, F);
            float luma = dot(colour, float3(0.2126, 0.7152, 0.0722));
            alpha = saturate(max(mix(alpha, 1.0, F), saturate(luma - 0.75) * 0.8));
        }
        return float4(finish(colour, glow, frame), alpha);
    }

    struct GroundVarying { float4 position [[position]]; float3 world; };

    vertex GroundVarying ground_vertex(uint index [[vertex_id]], constant FrameBlock &frame [[buffer(1)]]) {
        float2 corner = float2((index & 1) ? 1.0 : -1.0, (index & 2) ? 1.0 : -1.0);
        float3 world = float3(frame.ground.y + corner.x * frame.ground.w, frame.ground.x, frame.ground.z + corner.y * frame.ground.w);
        GroundVarying out;
        out.position = frame.viewProjection * float4(world, 1.0);
        out.world = world;
        return out;
    }

    fragment float4 ground_fragment(GroundVarying in [[stage_in]], constant FrameBlock &frame [[buffer(1)]], depth2d<float> shadowMap [[texture(0)]]) {
        float4 clip = frame.lightViewProjection * float4(in.world, 1.0);
        float3 ndc = clip.xyz / clip.w;
        float2 uv = float2(ndc.x, -ndc.y) * 0.5 + 0.5;
        if (any(uv < 0.0) || any(uv > 1.0)) discard_fragment();
        float R = frame.ground.w / 1.9, shade = 0.0;
        float spread = frame.shadow.x * frame.shadow.w * 2.0;
        float2 size = float2(shadowMap.get_width(), shadowMap.get_height());
        for (int i = 0; i < 12; i++) {
            uint2 texel = uint2(clamp((uv + kDisk[i] * spread) * size, float2(0.0), size - 1.0));
            float depth = shadowMap.read(texel);
            if (depth < ndc.z) {
                float height = (ndc.z - depth) * frame.key.w;
                shade += 1.0 - smoothstep(0.05 * R, 0.7 * R, height);
            }
        }
        float out = length(in.world.xz - frame.ground.yz) / frame.ground.w;
        float alpha = shade / 12.0 * frame.groundColor.a * (1.0 - smoothstep(0.55, 1.0, out));
        if (alpha <= 0.0) discard_fragment();
        return float4(encodeSRGB(frame.groundColor.rgb), alpha);
    }

    static inline float3 rayPoint(int2 p, float depth, constant FrameBlock &frame) {
        float3 ray = frame.rayBase.xyz + float(p.x) * frame.rayStepX.xyz + float(p.y) * frame.rayStepY.xyz;
        return frame.eye.xyz + ray * depth;
    }

    fragment float occlusion_fragment(Fullscreen in [[stage_in]], constant FrameBlock &frame [[buffer(1)]], texture2d<float> depths [[texture(0)]]) {
        int2 p = int2(in.position.xy);
        int2 limit = int2(depths.get_width(), depths.get_height()) - 1;
        float depth = depths.read(uint2(p)).r;
        if (depth <= 0.0) return 1.0;
        float3 centre = rayPoint(p, depth, frame);
        float3 axis[2];
        for (int a = 0; a < 2; a++) {
            int2 step = a == 0 ? int2(1, 0) : int2(0, 1);
            int2 plus = clamp(p + step, int2(0), limit), minus = clamp(p - step, int2(0), limit);
            float dp = depths.read(uint2(plus)).r, dm = depths.read(uint2(minus)).r;
            bool usePlus = dp > 0.0 && (dm <= 0.0 || abs(dp - depth) <= abs(dm - depth));
            if (usePlus) axis[a] = rayPoint(plus, dp, frame) - centre;
            else if (dm > 0.0) axis[a] = centre - rayPoint(minus, dm, frame);
            else axis[a] = float3(a == 0 ? 1.0 : 0.0, a == 0 ? 0.0 : 1.0, 0.0);
        }
        float3 N = normalize(cross(axis[0], axis[1]));
        if (dot(N, frame.eye.xyz - centre) < 0.0) N = -N;

        constexpr int pattern[16] = { 0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5 };
        float turn = (float(pattern[(p.x & 3) + (p.y & 3) * 4]) + 0.5) / 16.0;
        float reach = max(frame.occlusion.x, 1e-5);
        float pixelWidth = length(frame.rayStepX.xyz) * depth;
        float reachPixels = clamp(reach / max(pixelWidth, 1e-6), 2.0, 36.0);
        float sum = 0.0;
        for (int k = 0; k < 12; k++) {
            float angle = turn * 2.0 * M_PI_F + float(k) * 2.3999632;
            float radius = reachPixels * (float(k) + fract(7.0 * turn + 0.5)) / 12.0;
            int2 q = clamp(p + int2(rint(float2(cos(angle), sin(angle)) * radius)), int2(0), limit);
            float d = depths.read(uint2(q)).r;
            if (d <= 0.0) continue;
            float3 v = rayPoint(q, d, frame) - centre;
            float v2 = dot(v, v);
            float falloff = max(0.0, 1.0 - v2 / (reach * reach));
            sum += falloff * max(0.0, dot(v, N) - 0.03 * reach) / (v2 + 0.02 * reach * reach) * reach;
        }
        return saturate(1.0 - frame.occlusion.y * sum / 12.0);
    }

    fragment float occlusion_blur_fragment(Fullscreen in [[stage_in]], constant FrameBlock &frame [[buffer(1)]],
                                           texture2d<float> raw [[texture(0)]], texture2d<float> depths [[texture(1)]]) {
        int2 p = int2(in.position.xy);
        int2 limit = int2(raw.get_width(), raw.get_height()) - 1;
        float depth = depths.read(uint2(p)).r;
        if (depth <= 0.0) return 1.0;
        float reach = max(frame.occlusion.x * 0.25, 1e-5), value = 0.0, weight = 0.0;
        for (int y = -2; y < 2; y++) {
            for (int x = -2; x < 2; x++) {
                uint2 q = uint2(clamp(p + int2(x, y), int2(0), limit));
                float w = saturate(1.0 - abs(depths.read(q).r - depth) / reach);
                value += raw.read(q).r * w;
                weight += w;
            }
        }
        return weight > 1e-4 ? value / weight : 1.0;
    }

    """

    private static let illustrated = """
    // The illustrated look, and the physical path behind CANVAS_3D_STYLE=physical.
    // rim.xyz is the light; grade.x the stylized flag; emissive adds; sRGB encoded at the end, no tone map.
    fragment float4 illustrated_fragment(Varying in [[stage_in]], bool front [[front_facing]], constant FrameBlock &frame [[buffer(1)]], constant PartBlock &part [[buffer(2)]]) {
        float3 N;
        if (part.flags.y > 0.5) {
            N = normalize(cross(dfdx(in.world), dfdy(in.world)));
        } else {
            N = normalize(in.normal);
        }
        float3 V = normalize(frame.eye.xyz - in.world);
        if (part.flags.z > 0.5 && !front) N = -N;
        if (part.flags.y > 0.5 && dot(N, V) < 0.0) N = -N;
        float3 base = baseColour(part, in.uv);
        float metal = part.surface.y;
        float3 result;
        if (frame.grade.x > 0.5) {
            float3 L = normalize(frame.rim.xyz);
            float facing = dot(N, L);
            float lit = smoothstep(-0.08, 0.14, facing);
            float3 shade = base * mix(float3(0.50, 0.53, 0.66), float3(0.30, 0.32, 0.42), metal);
            float3 tone = mix(shade, base, lit) * mix(0.86, 1.0, smoothstep(-0.75, -0.35, facing));
            float shine = saturate(1.0 - part.surface.x);
            float highlight = smoothstep(0.985 - 0.06 * metal - 0.03 * (1.0 - shine), 0.995 - 0.06 * metal, dot(N, normalize(L + V)));
            result = mix(tone, float3(1.0), highlight * (0.35 + 0.55 * shine));
        } else {
            float3 diffuse = base * (1.0 - metal);
            float3 f0 = mix(float3(0.04), base, metal);
            // Specular filtering of the literal davinci_fragment.
            float3 variation = max(abs(dfdx(N)), abs(dfdy(N)));
            float rough = min(max(part.surface.x, 0.0525) + max(max(variation.x, variation.y), variation.z), 1.0);
            float up = dot(N, float3(0, 1, 0)) * 0.5 + 0.5;
            result = mix(float3(0.04231, 0.06124, 0.09758), float3(1.0), up) * 1.2 * diffuse / M_PI_F;
            float3 dirs[2] = { normalize(float3(3, 5, 4)), normalize(float3(-4, 2, -4)) };
            float3 colours[2] = { float3(2.2), float3(0.34670, 0.55201, 1.0) * 0.9 };
            for (int i = 0; i < 2; i++) {
                float3 L = dirs[i];
                float3 H = normalize(L + V);
                float nl = saturate(dot(N, L)), nh = saturate(dot(N, H)), nv = saturate(dot(N, V));
                float a = rough * rough, a2 = a * a, d = nh * nh * (a2 - 1.0) + 1.0;
                float fresnel = pow(1.0 - saturate(dot(V, H)), 5.0);
                float vis = 0.5 / max(nl * sqrt(a2 + (1.0 - a2) * nv * nv) + nv * sqrt(a2 + (1.0 - a2) * nl * nl), 1e-5);
                result += colours[i] * nl * (diffuse / M_PI_F + (f0 + (1.0 - f0) * fresnel) * a2 / (M_PI_F * d * d) * vis);
            }
        }
        result += part.emissive.rgb;
        return float4(encodeSRGB(result), part.color.a * part.surface.z);
    }

    """

    private static let inkPass = """
    struct InkBlock { float4 color; float halfWidth; float seamHalfWidth; float seamStrength; float seamShade; };

    // Distance to the nearest change of id: x against nothing (silhouette), y between parts (seam).
    static float2 edgeDistances(int2 p, constant float4 *table, uint count, bool hasClear, texture2d<uint> solid, texture2d<uint> clear) {
        int2 limit = int2(solid.get_width(), solid.get_height()) - 1;
        uint a = solid.read(uint2(p)).r, b = hasClear ? clear.read(uint2(p)).r : 0u;
        float2 nearest = float2(1e9);
        for (uint i = 0; i < count; i++) {
            uint2 q = uint2(clamp(p + int2(table[i].xy), int2(0), limit));
            uint qa = solid.read(q).r, qb = hasClear ? clear.read(q).r : 0u;
            if (qa == a && qb == b) continue;
            if ((qa == 0u) != (a == 0u)) nearest.x = min(nearest.x, table[i].z);
            else nearest.y = min(nearest.y, table[i].z);
        }
        return nearest;
    }

    fragment float4 ink_fragment(Fullscreen in [[stage_in]], constant InkBlock &ink [[buffer(0)]], constant float4 *table [[buffer(1)]],
                                 constant uint &count [[buffer(2)]], constant uint &hasClear [[buffer(3)]],
                                 texture2d<uint> solid [[texture(0)]], texture2d<uint> clear [[texture(1)]]) {
        float2 d = edgeDistances(int2(in.position.xy), table, count, hasClear != 0u, solid, clear);
        return ink.color * max(saturate(ink.halfWidth - d.x + 1.0), ink.seamStrength * saturate(ink.seamHalfWidth - d.y + 1.0));
    }

    struct InkAndShade { float4 colour [[color(0), index(0)]]; float4 keep [[color(0), index(1)]]; };

    fragment InkAndShade ink_and_seam_fragment(Fullscreen in [[stage_in]], constant InkBlock &ink [[buffer(0)]], constant float4 *table [[buffer(1)]],
                                               constant uint &count [[buffer(2)]], constant uint &hasClear [[buffer(3)]],
                                               texture2d<uint> solid [[texture(0)]], texture2d<uint> clear [[texture(1)]]) {
        float2 d = edgeDistances(int2(in.position.xy), table, count, hasClear != 0u, solid, clear);
        float4 pen = ink.color * saturate(ink.halfWidth - d.x + 1.0);
        float shade = 1.0 - ink.seamStrength * saturate(ink.seamHalfWidth - d.y + 1.0) * (1.0 - ink.seamShade);
        InkAndShade out;
        out.colour = float4(pen.rgb * shade, pen.a);
        out.keep = float4(float3((1.0 - pen.a) * shade), 1.0 - pen.a);
        return out;
    }

    """

    private static let overlay = """
    struct CapsuleBlock { float2 a; float2 b; float radius; float haloWidth; float4 color; float4 halo; };
    struct CapsuleVarying { float4 position [[position]]; uint instance [[flat]]; };

    vertex CapsuleVarying capsule_vertex(uint index [[vertex_id]], uint instance [[instance_id]],
                                         constant CapsuleBlock *capsules [[buffer(0)]], constant float2 &target [[buffer(1)]]) {
        CapsuleBlock c = capsules[instance];
        float margin = c.radius + c.haloWidth + 1.5;
        float2 low = min(c.a, c.b) - margin, high = max(c.a, c.b) + margin;
        float2 p = float2((index & 1) ? high.x : low.x, (index & 2) ? high.y : low.y);
        CapsuleVarying out;
        out.position = float4(p.x / target.x * 2.0 - 1.0, 1.0 - p.y / target.y * 2.0, 0.0, 1.0);
        out.instance = instance;
        return out;
    }

    fragment float4 capsule_fragment(CapsuleVarying in [[stage_in]], constant CapsuleBlock *capsules [[buffer(0)]]) {
        CapsuleBlock c = capsules[in.instance];
        float2 along = c.b - c.a;
        float span = dot(along, along);
        float t = span > 0.0 ? saturate(dot(in.position.xy - c.a, along) / span) : 0.0;
        float d = distance(in.position.xy, c.a + along * t);
        float4 core = c.color * saturate(c.radius - d + 0.5);
        float rim = c.haloWidth > 0.0 ? saturate(c.radius + c.haloWidth - d + 0.5) : 0.0;
        return core + c.halo * rim * (1.0 - core.a);
    }

    """

    private static let bake = """
    static float3 softbox(float3 d, float3 n, float hw, float hh, float intensity, float3 tint) {
        n = normalize(n);
        float k = dot(d, n);
        if (k <= 0.0) return float3(0.0);
        float3 helper = abs(n.y) > 0.95 ? float3(0, 0, 1) : float3(0, 1, 0);
        float3 u = normalize(cross(helper, n)), v = cross(n, u);
        float2 p = float2(dot(d, u), dot(d, v)) / k;
        return intensity * tint * (1.0 - smoothstep(-0.03, 0.03, max(abs(p.x) - hw, abs(p.y) - hh)));
    }

    static float3 roomRadiance(float3 d, float room) {
        float up = d.y;
        const float3 ceilingColour = float3(0.96, 0.97, 1.0), wall = float3(0.84, 0.86, 0.90), ground = float3(0.55, 0.53, 0.52);
        float3 c = up >= 0.0 ? mix(wall, ceilingColour, smoothstep(0.0, 0.85, up)) : mix(wall, ground, smoothstep(0.0, 0.3, -up));
        c *= room;
        c += softbox(d, float3(-0.55, 0.62, 0.56), 0.45, 0.32, 6.0, float3(1.0, 0.97, 0.92));
        c += softbox(d, float3(0.85, 0.22, 0.3), 0.10, 0.62, 3.0, float3(1.0));
        c += softbox(d, float3(0.0, 1.0, 0.0), 0.55, 0.40, 2.2, float3(1.0));
        c += softbox(d, float3(0.35, 0.45, -0.85), 0.40, 0.14, 2.4, float3(0.80, 0.88, 1.0));
        return c;
    }

    static float3 faceDirection(uint face, float2 st) {
        switch (face) {
        case 0: return normalize(float3(1.0, -st.y, -st.x));
        case 1: return normalize(float3(-1.0, -st.y, st.x));
        case 2: return normalize(float3(st.x, 1.0, st.y));
        case 3: return normalize(float3(st.x, -1.0, -st.y));
        case 4: return normalize(float3(st.x, -st.y, 1.0));
        default: return normalize(float3(-st.x, -st.y, -1.0));
        }
    }

    static inline float2 lowDiscrepancy(uint i, uint n) {
        uint bits = reverse_bits(i);
        return float2(float(i) / float(n), float(bits) * 2.3283064365386963e-10);
    }

    static void basis(float3 n, thread float3 &t, thread float3 &b) {
        float3 helper = abs(n.y) < 0.999 ? float3(0, 1, 0) : float3(1, 0, 0);
        t = normalize(cross(helper, n));
        b = cross(n, t);
    }

    kernel void bake_radiance(texturecube<float, access::write> cube [[texture(0)]], constant float &roughness [[buffer(0)]],
                              constant float &room [[buffer(1)]], uint3 id [[thread_position_in_grid]]) {
        uint size = cube.get_width();
        if (id.x >= size || id.y >= size) return;
        float2 st = (float2(id.xy) + 0.5) / float(size) * 2.0 - 1.0;
        float3 n = faceDirection(id.z, st);
        float3 total = float3(0.0);
        if (roughness <= 0.0) {
            total = roomRadiance(n, room);
        } else {
            float3 t, b;
            basis(n, t, b);
            float a = roughness * roughness, weight = 0.0;
            const uint samples = 192;
            for (uint i = 0; i < samples; i++) {
                float2 u = lowDiscrepancy(i, samples);
                float phi = 2.0 * M_PI_F * u.x;
                float cosTheta = sqrt((1.0 - u.y) / (1.0 + (a * a - 1.0) * u.y));
                float sinTheta = sqrt(max(0.0, 1.0 - cosTheta * cosTheta));
                float3 h = normalize(t * (cos(phi) * sinTheta) + b * (sin(phi) * sinTheta) + n * cosTheta);
                float3 l = reflect(-n, h);
                float nl = dot(n, l);
                if (nl > 0.0) { total += roomRadiance(l, room) * nl; weight += nl; }
            }
            total /= max(weight, 1e-4);
        }
        cube.write(float4(total, 1.0), uint2(id.xy), id.z);
    }

    kernel void bake_irradiance(texturecube<float, access::write> cube [[texture(0)]], constant float &room [[buffer(1)]], uint3 id [[thread_position_in_grid]]) {
        uint size = cube.get_width();
        if (id.x >= size || id.y >= size) return;
        float2 st = (float2(id.xy) + 0.5) / float(size) * 2.0 - 1.0;
        float3 n = faceDirection(id.z, st);
        float3 t, b, total = float3(0.0);
        basis(n, t, b);
        const uint samples = 512;
        for (uint i = 0; i < samples; i++) {
            float2 u = lowDiscrepancy(i, samples);
            float phi = 2.0 * M_PI_F * u.x, r = sqrt(u.y);
            float3 l = t * (cos(phi) * r) + b * (sin(phi) * r) + n * sqrt(max(0.0, 1.0 - u.y));
            total += roomRadiance(l, room);
        }
        cube.write(float4(total / float(samples), 1.0), uint2(id.xy), id.z);
    }

    """
}
