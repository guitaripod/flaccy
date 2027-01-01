#include <metal_stdlib>
using namespace metal;

/// A ring spreading over the water from one place: a finger that touched it, or a hi-hat that fell on it like rain.
struct Drop {
    float2 place;
    float age;
    float strength;
    float speed;
    float width;
    float2 spare;
};

/// A button's glass, a lens that lies on the water. `ResonanceLensUniforms` in Swift has the same layout.
struct Lens {
    float2 centre;
    float2 extent;
    float radius;
    float strength;
    float looseness;
    float spare;
};

/// What one frame is drawn from, in points and seconds. `ResonanceUniforms` in Swift has the same layout.
struct Water {
    float2 size;
    float pixelsPerPoint;
    float pointsPerCell;
    float2 coverCentre;
    float2 coverHalf;
    float2 sourceCentre;
    float2 sourceHalf;
    float sourceRadius;
    float coverRadius;
    float roundness;
    float roundReach;
    float column;
    float seconds;
    float rippleSpeed;
    float ringSpeed;
    float rippleLift;
    float kickLift;
    float snareLift;
    float dropLift;
    float reach;
    float stretch;
    float still;
    float bend;
    float split;
    float crest;
    float ringLight;
    float brightness;
    float coverBlend;
    float pictureBlend;
    float pictureStrength;
    float reflectionStrength;
    float sheetBend;
    float sheetLight;
    float calmWords;
    float calmPage;
    float push;
    float rise;
    float poolPixels;
    float grain;
    float shade;
    float coverShows;
    float2 hole;
    float2 corner;
    float3 ground;
    float4 pictureFit;
    float4 zones[4];
    Drop drops[12];
};

/// One of the ripples the music can make. `ResonanceVoice` in Swift has the same layout.
struct Voice {
    float band;
    float wave;
    float rate;
    float phase;
    float weight;
    float reach;
    float2 spare;
};

constant float tapeColumns = 2048.0;
constant float tapeRows = 128.0;
constant float columnsPerSecond = 120.0;
constant float tableReach = 1152.0;
constant int voicesPerOrder = 3;
constant float2 keyLight = float2(-0.3489, -0.9371);

constexpr sampler tape(coord::normalized, s_address::repeat, t_address::clamp_to_edge, filter::linear);
constexpr sampler smooth(coord::normalized, address::clamp_to_edge, filter::linear);
constexpr sampler mirrored(coord::normalized, address::mirrored_repeat, filter::linear, mip_filter::linear);

static float roundedDistance(float2 p, float2 extent, float radius) {
    float2 q = abs(p) - extent + radius;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
}

/// How far a place lies from the edge of what the ripples come from: along its straight edges close by, in circles further
/// out, as waves round off what made them.
static float rippleDistance(float2 p, constant Water &u) {
    float straight = roundedDistance(p, u.sourceHalf, u.sourceRadius);
    float round = smoothstep(0.0, u.roundReach, max(straight, 0.0)) * u.roundness;
    return mix(straight, length(p) - max(u.sourceHalf.x, u.sourceHalf.y), round);
}

/// How far a place lies from the middle of the cover for a drum's ring: a circle in the middle, the cover's own shape at
/// its edge, a circle again out on the water.
static float ringDistance(float2 p, constant Water &u) {
    float2 s = abs(p) / u.sourceHalf;
    float half_ = max(u.sourceHalf.x, u.sourceHalf.y);
    float beyond = max(max(s.x, s.y) - 1.0, 0.0) * half_;
    float n = 2.0 + 2.2 * exp(-beyond / 130.0) * smoothstep(0.1, 1.0, max(s.x, s.y));
    return pow(pow(s.x + 1e-4, n) + pow(s.y + 1e-4, n), 1.0 / n) * half_;
}

/// How loud a voice's band was when the waves now `distance` away left the cover, on the left and on the right. Waves of
/// one length cannot swell and fade faster than one of them takes to pass, so the sound is taken over that long.
static float2 heard(texture2d<float> bands, constant Voice &voice, float column) {
    float2 sum = 0.0;
    float weights[5] = { 0.0545, 0.2443, 0.4024, 0.2443, 0.0545 };
    for (int tap = 0; tap < 5; tap++) {
        float at = column + float(tap - 2) * voice.reach * 0.5;
        sum += bands.sample(tape, float2((at + 0.5) / tapeColumns, (voice.band + 0.5) / tapeRows), level(0)).rg * weights[tap];
    }
    return sum;
}

/// Works the ripples out once for every distance from the cover and every number of lobes around it, so that a place on
/// the water only has to add up twelve of them.
kernel void resonance_voices(
    uint2 at [[thread_position_in_grid]], constant Water &u [[buffer(0)]], constant Voice *voices [[buffer(1)]],
    texture2d<float> bands [[texture(0)]], texture2d<float, access::write> table [[texture(1)]]
) {
    float distance = (float(at.x) + 0.5) / float(table.get_width()) * tableReach;
    float column = u.column - distance / u.rippleSpeed * columnsPerSecond;
    float2 cosines = 0.0, sines = 0.0;
    for (int index = 0; index < voicesPerOrder; index++) {
        constant Voice &voice = voices[at.y * voicesPerOrder + index];
        float turn = (distance / voice.wave - u.seconds * voice.rate) * 2.0 * M_PI_F;
        float2 strong = heard(bands, voice, column) * voice.weight * voice.wave;
        cosines += strong * cos(turn + voice.phase);
        sines += strong * sin(turn + voice.phase * 1.7);
    }
    table.write(float4(cosines, sines), at);
}

/// One of the tape's drums at a fraction of a column, smoothed by a cubic so that a ring has no corners.
static float blow(texture2d<float> pulses, float column, int channel) {
    float from = floor(column);
    float f = column - from;
    float f2 = f * f, f3 = f2 * f;
    float w0 = (1.0 - 3.0 * f + 3.0 * f2 - f3) / 6.0;
    float w1 = (4.0 - 6.0 * f2 + 3.0 * f3) / 6.0;
    float w3 = f3 / 6.0;
    float g0 = w0 + w1, g1 = 1.0 - g0;
    float x0 = (from - 0.5 + w1 / g0) / tapeColumns;
    float x1 = (from + 1.5 + w3 / g1) / tapeColumns;
    float raw = pulses.sample(tape, float2(x0, 0.5), level(0))[channel] * g0 + pulses.sample(tape, float2(x1, 0.5), level(0))[channel] * g1;
    return raw * 2.0 - 1.0;
}

/// The ripples of the notes at one place: the low voices of the sound in round waves, the others in lobes that turn
/// around the cover, the left channel on its left and the right one on its right.
static float ripples(float2 p, float distance, texture2d<float> table, constant Water &u) {
    float inside = exp(min(distance, 0.0) / 7.0);
    if (inside < 0.01) return 0.0;
    float angle = atan2(p.x, p.y);
    float right = mix(smoothstep(-0.6, 0.6, angle), 0.5, smoothstep(2.3, 3.14, abs(angle)));
    float2 step = float2(cos(angle), sin(angle));
    float2 spin = float2(1.0, 0.0);
    float along = max(distance, 0.0) / tableReach;
    float orders = float(table.get_height());
    float total = 0.0;
    for (int order = 0; order < int(orders); order++) {
        float4 part = table.sample(smooth, float2(along, (float(order) + 0.5) / orders), level(0));
        total += mix(part.x, part.y, right) * spin.x + mix(part.z, part.w, right) * spin.y;
        for (int turn = 0; turn < 3; turn++) spin = float2(spin.x * step.x - spin.y * step.y, spin.x * step.y + spin.y * step.x);
    }
    return total * u.rippleLift * mix(0.30, 1.0, exp(-max(distance, 0.0) / u.reach)) * inside;
}

/// How high a kick's ring stands `far` from the middle of the cover.
static float ridden(texture2d<float> pulses, float far, constant Water &u) {
    return blow(pulses, u.column - far / u.ringSpeed * columnsPerSecond, 0) * smoothstep(0.0, 46.0, far) * exp(-far / (u.reach * 2.4));
}

static float dropRings(float2 point, constant Water &u) {
    float total = 0.0;
    for (int index = 0; index < 12; index++) {
        constant Drop &drop = u.drops[index];
        if (drop.strength <= 0.0) break;
        float x = (length(point - drop.place) - drop.age * drop.speed) / drop.width;
        if (abs(x) > 4.0) continue;
        float swell = smoothstep(0.0, 0.05, drop.age) * exp(-drop.age * 90.0 / drop.speed * 3.2);
        total += drop.strength * drop.width * swell * exp(-0.5 * x * x) * cos(x * 1.9);
    }
    return total * u.dropLift;
}

/// The height of the water, cell by cell, and of the cover that lies on it like a wet sheet. The second number is the
/// drums' rings alone, which carry a light of their own, and the third how loud the music was when it left the cover.
kernel void resonance_height(
    uint2 at [[thread_position_in_grid]], constant Water &u [[buffer(0)]],
    texture2d<float> table [[texture(0)]], texture2d<float> pulses [[texture(1)]], texture2d<float, access::write> height [[texture(2)]]
) {
    float2 point = (float2(at) + 0.5) * u.pointsPerCell - u.pointsPerCell * 2.0;
    float2 p = point - u.sourceCentre;
    float distance = rippleDistance(p, u);
    float far = ringDistance(p, u);
    float kick = ridden(pulses, far, u);
    float edge = abs(distance);
    float snare = blow(pulses, u.column - edge / (u.ringSpeed * 0.62) * columnsPerSecond, 1) * exp(-edge / (distance < 0.0 ? 34.0 : 150.0));
    float loud = pulses.sample(tape, float2((u.column - max(distance, 0.0) / u.rippleSpeed * columnsPerSecond + 0.5) / tapeColumns, 0.5), level(0)).a;
    float rings = kick * u.kickLift + snare * u.snareLift;
    height.write(float4(ripples(p, distance, table, u) + rings + dropRings(point, u), kick + snare * 0.45, loud, 0.0), at);
}

/// How much a place lies behind words, where the water keeps quieter: three places around the cover, and the fourth what
/// lyrics or the queue fill.
static float calmAt(float2 point, constant Water &u) {
    float calm = 0.0;
    for (int zone = 0; zone < 4; zone++) {
        float4 words = u.zones[zone];
        if (words.z <= 0.0) continue;
        float strength = zone < 3 ? u.calmWords : u.calmPage;
        calm = max(calm, strength * (1.0 - smoothstep(0.0, 40.0, length(max(abs(point - words.xy) - words.zw, 0.0)))));
    }
    return calm;
}

/// The water's slope, which is what light turns on, how much brighter a drum's ring makes it there, and how strongly its
/// crests shine. All three are less behind words.
kernel void resonance_slope(
    uint2 at [[thread_position_in_grid]], constant Water &u [[buffer(0)]],
    texture2d<float, access::read> height [[texture(0)]], texture2d<float, access::write> slope [[texture(1)]]
) {
    int2 last = int2(height.get_width(), height.get_height()) - 1;
    auto h = [&](int x, int y) { return height.read(uint2(clamp(int2(at) + int2(x, y), int2(0), last))).r; };
    float across = (h(1, -1) + 2.0 * h(1, 0) + h(1, 1) - h(-1, -1) - 2.0 * h(-1, 0) - h(-1, 1)) / (8.0 * u.pointsPerCell);
    float down = (h(-1, 1) + 2.0 * h(0, 1) + h(1, 1) - h(-1, -1) - 2.0 * h(0, -1) - h(1, -1)) / (8.0 * u.pointsPerCell);
    float4 here = height.read(at);
    float calm = calmAt((float2(at) + 0.5) * u.pointsPerCell - u.pointsPerCell * 2.0, u);
    float light = 1.0 + u.ringLight * here.g * (1.0 - 0.5 * calm);
    float shine = mix(0.35, 1.15, here.b) * (1.0 - 0.75 * calm);
    slope.write(float4(float2(across, down) * (1.0 - 0.55 * calm), light, shine), at);
}

/// The slope at a point, between the cells by a cubic: straight lines between them would show as facets in the light.
static float4 waveAt(texture2d<float> slope, float2 point, constant Water &u) {
    float2 size = float2(slope.get_width(), slope.get_height());
    float2 at = (point + u.pointsPerCell * 2.0) / u.pointsPerCell - 0.5;
    float2 from = floor(at);
    float2 f = at - from;
    float2 f2 = f * f, f3 = f2 * f;
    float2 w0 = (1.0 - 3.0 * f + 3.0 * f2 - f3) / 6.0;
    float2 w1 = (4.0 - 6.0 * f2 + 3.0 * f3) / 6.0;
    float2 w3 = f3 / 6.0;
    float2 g0 = w0 + w1;
    float2 g1 = 1.0 - g0;
    float2 low = (from - 0.5 + w1 / g0) / size;
    float2 high = (from + 1.5 + w3 / g1) / size;
    return slope.sample(smooth, low) * g0.x * g0.y
        + slope.sample(smooth, float2(high.x, low.y)) * g1.x * g0.y
        + slope.sample(smooth, float2(low.x, high.y)) * g0.x * g1.y
        + slope.sample(smooth, high) * g1.x * g1.y;
}

struct ScreenVertex {
    float4 position [[position]];
};

/// The screen as a strip around the part of it the cover hides, which nobody has to see drawn.
vertex ScreenVertex resonance_screen_vertex(uint vertexID [[vertex_id]], constant Water &u [[buffer(0)]]) {
    uint corner = (vertexID / 2) % 4;
    float2 side = float2(corner == 1 || corner == 2 ? 1.0 : -1.0, corner >= 2 ? 1.0 : -1.0);
    float2 point = vertexID % 2 == 0 ? (side * 0.5 + 0.5) * u.size : u.coverCentre + side * u.hole;
    ScreenVertex out;
    out.position = float4(point.x / u.size.x * 2.0 - 1.0, 1.0 - point.y / u.size.y * 2.0, 0.0, 1.0);
    return out;
}

static half grain(float2 p) {
    return half(fract(52.9829189 * fract(dot(p, float2(0.06711056, 0.00583715)))));
}

/// What the water is drawn from, besides the numbers.
struct Maps {
    texture2d<float> slopes [[texture(0)]];
    texture2d<half> cover [[texture(1)]];
    texture2d<half> coming [[texture(2)]];
    texture2d<half> picture [[texture(3)]];
    texture2d<half> comingPicture [[texture(4)]];
};

/// The cover as the water mirrors it, its colours drawn slightly apart; the old one until the new one has come in.
static half3 mirroredCover(Maps maps, float2 at, float2 bent, float blur, constant Water &u) {
    half3 seen;
    seen.r = maps.cover.sample(mirrored, at + bent * (1.0 - u.split), level(blur)).r;
    seen.g = maps.cover.sample(mirrored, at + bent, level(blur)).g;
    seen.b = maps.cover.sample(mirrored, at + bent * (1.0 + u.split), level(blur)).b;
    if (u.coverBlend > 0.0) seen = mix(seen, maps.coming.sample(mirrored, at + bent, level(blur)).rgb, half(u.coverBlend));
    return seen;
}

/// The level of the cover at which nothing smaller than a pixel is left where a wave squeezes the mirror image together, nor
/// anything smaller than the distance its colours are drawn apart. Without it a steep wave is ringed by thin coloured lines.
static float squeezedLevel(texture2d<half> cover, float2 at, float2 bent, constant Water &u) {
    float2 texels = float2(cover.get_width(), cover.get_height());
    float2 across = dfdx(at) * texels, down = dfdy(at) * texels, apart = bent * u.split * 1.5 * texels;
    return 0.5 * log2(max(max(dot(across, across), dot(down, down)), max(dot(apart, apart), 1.0)));
}

/// A point of light on the water, where its slope throws a lamp back at the eye. What is smaller than a pixel is spread over
/// one and is as much dimmer, so that no lone pixel lights up. `steepness` is how much the slope changes over a pixel.
static half glint(float2 off, float sharpness, float steepness) {
    float spread = 1.0 + sharpness * 2.0 * steepness;
    float distance = dot(off, off) * sharpness;
    if (distance > spread * 6.0) return 0.0h;
    return half(exp(-distance / spread) / spread);
}

/// Light given back by water: fuller colours than the cover's own, and bright places held down.
static half3 steeped(half3 seen) {
    half grey = dot(seen, half3(0.299h, 0.587h, 0.114h));
    half3 rich = max(mix(half3(grey), seen, 1.65h), 0.0h);
    return rich / (0.45h + 0.75h * max(grey, max3(rich.r, rich.g, rich.b) * 0.7h));
}

/// Holds down what is brighter than two fifths of full light, with no edge to it. A white cover would flash on every crest,
/// which hides the words beside it and is hard on some eyes.
static half3 softened(half3 light) {
    half most = max3(light.r, light.g, light.b), over = max(most - 0.4h, 0.0h);
    return light * ((most - over + over / (1.0h + 1.6h * over)) / max(most, 1e-3h));
}

/// The water at a point: the cover's mirror image broken by the ripples, a light from above on their crests, and the picture
/// chosen for the player deep down in it. Behind lyrics or the queue only the cover's colours are mirrored, since no line of
/// it is to run through the words.
static half3 water(float2 point, Maps maps, constant Water &u) {
    float2 p = point - u.coverCentre;
    float distance = max(roundedDistance(p, u.coverHalf, u.coverRadius), 0.0);
    float4 wave = waveAt(maps.slopes, point, u);
    float2 slope = wave.xy, bent = slope * u.bend;
    float2 held = clamp(p, -u.coverHalf, u.coverHalf);
    float2 at = (held + (p - held) * u.stretch) / u.coverHalf * 0.5 + 0.5;
    float top = float(maps.cover.get_num_mip_levels()) - 1.0;
    float depth = top - 7.0 + distance / 130.0 + 2.5 * u.calmPage;
    float blur = clamp(max(depth, squeezedLevel(maps.cover, at + bent, bent, u)), 0.0, max(top - 2.0, 0.0));
    half3 seen = steeped(mirroredCover(maps, at, bent, blur, u));
    half fade = half(exp(-distance / u.reach));
    half toward = half(dot(slope, -p) * rsqrt(max(dot(p, p), 1.0)));
    half facing = half(dot(slope, keyLight));
    half crest = smoothstep(0.15h, 0.33h, facing) * (1.0h - smoothstep(0.36h, 0.60h, facing)) * half(u.crest * wave.w) * mix(0.2h, 1.0h, fade);
    float2 across = dfdx(slope), down = dfdy(slope);
    float steepness = dot(across, across) + dot(down, down);
    half glitter = (glint(slope - keyLight * 0.26, 1100.0, steepness) + glint(slope + keyLight * 0.34, 1500.0, steepness))
        * half(u.crest * wave.w) * mix(0.25h, 1.0h, fade);
    half still = half(u.still) * clamp(0.5h + toward * 2.4h, 0.0h, 1.6h) * mix(0.22h, 1.0h, fade);
    half3 light = seen * (still + 0.9h * crest + 0.4h * glitter) + (0.12h * crest + 0.6h * glitter);
    half3 colour = half3(u.ground) + light * half(wave.z * u.reflectionStrength);
    if (u.pictureStrength > 0.0) {
        float2 deep = point / u.size * u.pictureFit.xy + u.pictureFit.zw + slope * 0.030;
        half3 bed = maps.picture.sample(smooth, deep).rgb;
        if (u.pictureBlend > 0.0) bed = mix(bed, maps.comingPicture.sample(smooth, deep).rgb, half(u.pictureBlend));
        colour += bed * half(u.pictureStrength) * (0.9h + 0.5h * toward);
    }
    half shore = saturate(1.0h - half(distance) * (1.0h / 15.0h));
    return softened(max(colour * half(u.brightness) * (1.0h - 0.55h * shore * shore * shore * half(u.shade)), 0.0h));
}

/// The water at a point, out of the picture it was drawn in.
static half3 poured(texture2d<half> pool, float2 point, constant Water &u) {
    return pool.sample(smooth, point * u.poolPixels / float2(pool.get_width(), pool.get_height())).rgb;
}

/// The water around the cover. It is softer than a screen is sharp, so it is drawn in fewer pixels than the screen has.
fragment half4 resonance_water_fragment(ScreenVertex in [[stage_in]], constant Water &u [[buffer(0)]], Maps maps) {
    return half4(water(in.position.xy / u.pixelsPerPoint, maps, u), 1.0h);
}

/// The water as it lies on the screen. While it is still, a grain keeps its darkest shades from showing as steps, which
/// nobody could see on waves.
fragment half4 resonance_surface_fragment(ScreenVertex in [[stage_in]], constant Water &u [[buffer(0)]], texture2d<half> pool [[texture(0)]]) {
    half3 colour = poured(pool, in.position.xy / u.pixelsPerPoint, u);
    if (u.grain > 0.0) colour += (grain(in.position.xy) - 0.5h) * half(u.grain) / 255.0h;
    return half4(colour, 1.0h);
}

struct LensVertex {
    float4 position [[position]];
    float2 offset;
    float2 centre [[flat]];
    float2 extent [[flat]];
    float radius [[flat]];
    float strength [[flat]];
};

/// What a drum's ring does to something that floats at a place: how far it pushes it from the cover, and how much larger it
/// is on top of the ring.
static float3 ride(texture2d<float> height, float2 place, constant Water &u) {
    float2 cell = (place / u.pointsPerCell + 2.0) / float2(height.get_width(), height.get_height());
    float ring = height.sample(smooth, cell, level(0)).g;
    return float3(normalize(place - u.sourceCentre + 1e-4) * ring * u.push, ring * u.rise);
}

/// The glass where it floats just now, on the same ring as the button whose glass it is.
vertex LensVertex resonance_lens_vertex(
    uint vertexID [[vertex_id]], uint lens [[instance_id]], constant Water &u [[buffer(0)]], constant Lens *lenses [[buffer(1)]],
    texture2d<float> height [[texture(0)]]
) {
    constant Lens &button = lenses[lens];
    float3 moved = ride(height, button.centre, u) * button.looseness;
    LensVertex out;
    out.centre = button.centre + moved.xy;
    out.extent = button.extent * (1.0 + moved.z);
    out.radius = button.radius * (1.0 + moved.z);
    out.strength = button.strength;
    out.offset = float2(vertexID & 1 ? 1.0 : -1.0, vertexID & 2 ? 1.0 : -1.0) * (out.extent + 1.0);
    float2 point = out.centre + out.offset;
    out.position = float4(point.x / u.size.x * 2.0 - 1.0, 1.0 - point.y / u.size.y * 2.0, 0.0, 1.0);
    return out;
}

/// A button's glass: the water seen through it is gathered in at its rim, and a light runs around the rim with every wave
/// that passes under it.
fragment half4 resonance_lens_fragment(
    LensVertex in [[stage_in]], constant Water &u [[buffer(0)]], texture2d<half> pool [[texture(0)]], texture2d<float> slopes [[texture(1)]]
) {
    float edge = roundedDistance(in.offset, in.extent, in.radius);
    half inside = half(clamp(0.5 - edge * u.pixelsPerPoint, 0.0, 1.0)) * half(in.strength);
    float2 q = abs(in.offset) - in.extent + in.radius;
    float2 out_ = q.x > 0.0 && q.y > 0.0 ? normalize(q) : q.x > q.y ? float2(1.0, 0.0) : float2(0.0, 1.0);
    out_ *= select(float2(-1.0), float2(1.0), in.offset >= 0.0);
    float rim = clamp(1.0 + edge / 13.0, 0.0, 1.0);
    float gathered = 1.0 - sqrt(max(1.0 - rim * rim, 0.0));
    float2 point = in.centre + in.offset - out_ * gathered * 22.0;
    half3 colour = poured(pool, point, u) * 1.12h + 0.018h;
    float2 slope = slopes.sample(smooth, (point / u.pointsPerCell + 2.0) / float2(slopes.get_width(), slopes.get_height())).xy;
    half lit = half(dot(out_, keyLight));
    half thin = half(rim * rim);
    thin *= thin;
    half swept = half(saturate(dot(slope, out_) * 3.0));
    half glow = thin * thin * (0.05h + 0.34h * max(lit, 0.0h) + 0.16h * max(-lit, 0.0h)) + thin * swept * 0.45h;
    return half4((colour + glow) * inside, inside);
}

struct SheetVertex {
    float4 position [[position]];
    float2 uv;
};

/// The cover's own place, and a pixel more all round for its edge.
vertex SheetVertex resonance_sheet_vertex(uint vertexID [[vertex_id]], constant Water &u [[buffer(0)]]) {
    float2 corner = float2(vertexID & 1 ? 1.0 : -1.0, vertexID & 2 ? 1.0 : -1.0) * (1.0 + 1.0 / (u.coverHalf * u.pixelsPerPoint));
    float2 point = u.coverCentre + corner * u.coverHalf;
    SheetVertex out;
    out.position = float4(point.x / u.size.x * 2.0 - 1.0, 1.0 - point.y / u.size.y * 2.0, 0.0, 1.0);
    out.uv = corner * 0.5 + 0.5;
    return out;
}

/// How far a place lies outside the cover's edge, whose corners may be curves that run into the straight sides without a
/// seam, as the system draws them: a power of 2 makes them quarter circles, a higher one fills them out.
static float sheetDistance(float2 p, constant Water &u) {
    float2 q = abs(p) - u.coverHalf + u.corner.x;
    if (min(q.x, q.y) <= 0.0) return max(q.x, q.y) - u.corner.x;
    float away = pow(pow(q.x, u.corner.y) + pow(q.y, u.corner.y), 1.0 / u.corner.y);
    return (away - u.corner.x) / length(pow(q / away, u.corner.y - 1.0));
}

/// The cover as a wet sheet on the water: a ring that passes under it bends what is printed and slides a light over it. It
/// lies dot for dot on the screen, and a ring is wide against a cell of the water, so one look at either map is enough.
fragment half4 resonance_sheet_fragment(SheetVertex in [[stage_in]], constant Water &u [[buffer(0)]], Maps maps) {
    float2 point = in.position.xy / u.pixelsPerPoint;
    float2 slope = maps.slopes.sample(smooth, (point / u.pointsPerCell + 2.0) / float2(maps.slopes.get_width(), maps.slopes.get_height())).xy;
    float2 uv = in.uv + slope * u.sheetBend;
    half3 colour = maps.cover.sample(smooth, uv, level(0)).rgb;
    if (u.coverBlend > 0.0) colour = mix(colour, maps.coming.sample(smooth, uv, level(0)).rgb, half(u.coverBlend));
    half facing = half(dot(slope, keyLight)) * half(u.sheetLight);
    colour = colour * (1.0h - 0.6h * max(-facing, 0.0h)) + (colour * 0.55h + 0.25h) * max(facing, 0.0h);
    half inside = half(clamp(0.5 - sheetDistance(point - u.coverCentre, u) * u.pixelsPerPoint, 0.0, 1.0));
    return half4(colour, 1.0h) * inside * half(u.coverShows);
}

/// A picture of words or buttons that lie on the water. `ResonancePrintUniforms` in Swift has the same layout.
struct Print {
    float2 corner;
    float2 offset;
    float turn;
    float looseness;
    float strength;
    float spare;
};

/// A part of such a picture with something in it, in its own pixels. `ResonancePrint.Cell` in Swift has the same layout.
struct Cell {
    ushort2 corner;
    ushort2 size;
    ushort stiff;
    ushort spare[3];
};

struct PrintVertex {
    float4 position [[position]];
    float2 pixel [[center_no_perspective]];
};

/// Words bend as a ring runs through them; a button rides on it in one piece, as its glass does.
vertex PrintVertex resonance_print_vertex(
    uint vertexID [[vertex_id]], uint at [[instance_id]], constant Water &u [[buffer(0)]], constant Print &print [[buffer(1)]],
    constant Cell *cells [[buffer(2)]], constant float2 *middles [[buffer(3)]], texture2d<float> height [[texture(0)]]
) {
    constant Cell &cell = cells[at];
    float2 pixel = float2(cell.corner) + float2(cell.size) * float2(vertexID & 1, vertexID >> 1);
    float2 point = print.corner + pixel / u.pixelsPerPoint;
    if (cell.stiff > 0) {
        float2 middle = middles[cell.stiff - 1];
        float3 moved = ride(height, middle, u) * print.looseness;
        point = middle + (point - middle) * (1.0 + moved.z) + moved.xy;
    } else {
        point += ride(height, point, u).xy * print.looseness;
    }
    PrintVertex out;
    out.position = float4(point.x / u.size.x * 2.0 - 1.0, 1.0 - point.y / u.size.y * 2.0, 0.0, 1.0);
    out.pixel = pixel + print.offset;
    return out;
}

/// A title that is longer than its place runs through it again and again, every `turn` pixels.
fragment half4 resonance_print_fragment(PrintVertex in [[stage_in]], constant Print &print [[buffer(1)]], texture2d<half> picture [[texture(0)]]) {
    constexpr sampler printed(coord::pixel, address::clamp_to_zero, filter::linear);
    float2 pixel = in.pixel;
    if (print.turn > 0.0) pixel.x -= print.turn * floor(pixel.x / print.turn);
    return picture.sample(printed, pixel) * half(print.strength);
}

/// The scrubber's line, a string over the water. `ResonanceStringUniforms` in Swift has the same layout.
struct Bar {
    float2 ends;
    float middle;
    float played;
    float lift;
    float width;
    float bead;
    float strength;
};

constant int stringModes = 14;
constant int stringSegments = 128;

/// How high the string stands at each place along it: fourteen ways a string held at both ends can swing, each as strong
/// as its part of the music and slowed down until it can be seen.
kernel void resonance_string(
    uint at [[thread_position_in_grid]], constant Water &u [[buffer(0)]], device float *heights [[buffer(1)]], texture2d<float> bands [[texture(0)]]
) {
    float s = float(at) / float(stringSegments);
    float y = 0.0;
    for (int mode = 1; mode <= stringModes; mode++) {
        float n = float(mode);
        float band = 3.0 + pow((n - 0.5) / float(stringModes), 0.85) * 82.0;
        float2 both = bands.sample(tape, float2((u.column + 0.5) / tapeColumns, (band + 0.5) / tapeRows), level(0)).rg;
        y += max(both.x, both.y) * sin(n * M_PI_F * s) * cos(2.0 * M_PI_F * (2.0 + n * 0.75) * u.seconds + n * 1.9) / pow(n, 0.55);
    }
    heights[at] = y;
}

static float2 onString(int step, constant Bar &bar, device const float *heights) {
    return float2(mix(bar.ends.x, bar.ends.y, float(step) / float(stringSegments)), bar.middle - heights[clamp(step, 0, stringSegments)] * bar.lift);
}

struct StringVertex {
    float4 position [[position]];
    float across [[center_no_perspective]];
    float along [[center_no_perspective]];
    float beyond [[center_no_perspective]];
};

/// The string's band, a strip of segments with one more at either end that the round ends are drawn in.
vertex StringVertex resonance_string_vertex(
    uint vertexID [[vertex_id]], constant Water &u [[buffer(0)]], constant Bar &bar [[buffer(1)]], device const float *heights [[buffer(2)]]
) {
    int step = int(vertexID / 2) - 1;
    int held = clamp(step, 0, stringSegments);
    float side = vertexID % 2 == 0 ? -1.0 : 1.0;
    float2 along = normalize(onString(held + 1, bar, heights) - onString(held - 1, bar, heights));
    float reach = bar.width * 0.5 + 1.0 / u.pixelsPerPoint;
    float end = step < 0 ? -1.0 : step > stringSegments ? 1.0 : 0.0;
    float2 point = onString(held, bar, heights) + float2(-along.y, along.x) * side * reach + along * end * reach;
    StringVertex out;
    out.position = float4(point.x / u.size.x * 2.0 - 1.0, 1.0 - point.y / u.size.y * 2.0, 0.0, 1.0);
    out.across = side * reach * u.pixelsPerPoint;
    out.along = float(held) / float(stringSegments);
    out.beyond = abs(end) * reach * u.pixelsPerPoint;
    return out;
}

fragment half4 resonance_string_fragment(StringVertex in [[stage_in]], constant Water &u [[buffer(0)]], constant Bar &bar [[buffer(1)]]) {
    float body = clamp(bar.width * 0.5 * u.pixelsPerPoint - length(float2(in.across, in.beyond)) + 0.5, 0.0, 1.0);
    float played = 1.0 - smoothstep(bar.played - 0.002, bar.played + 0.002, in.along);
    return half4(half(mix(0.30, 1.0, played) * body * bar.strength));
}

struct BeadVertex {
    float4 position [[position]];
    float2 offset [[center_no_perspective]];
};

/// The bead that rides the string where the song is.
vertex BeadVertex resonance_bead_vertex(
    uint vertexID [[vertex_id]], constant Water &u [[buffer(0)]], constant Bar &bar [[buffer(1)]], device const float *heights [[buffer(2)]]
) {
    float2 corner = float2(vertexID & 1 ? 1.0 : -1.0, vertexID & 2 ? 1.0 : -1.0);
    float at = bar.played * float(stringSegments);
    int before = int(at);
    float2 middle = mix(onString(before, bar, heights), onString(before + 1, bar, heights), at - float(before));
    BeadVertex out;
    out.offset = corner * (bar.bead + 1.0);
    float2 point = middle + out.offset;
    out.position = float4(point.x / u.size.x * 2.0 - 1.0, 1.0 - point.y / u.size.y * 2.0, 0.0, 1.0);
    return out;
}

fragment half4 resonance_bead_fragment(BeadVertex in [[stage_in]], constant Water &u [[buffer(0)]], constant Bar &bar [[buffer(1)]]) {
    return half4(half(clamp((bar.bead - length(in.offset)) * u.pixelsPerPoint + 0.5, 0.0, 1.0) * bar.strength));
}
