#include <metal_stdlib>
using namespace metal;

struct Uniforms { float2 view; float t; float radius; float4 page; float4 slot; };
struct Point { float4 at [[position]]; float across; float down; float height; float form; };

constant int columns = 128;
constant float margin = 36; // room for the shadow, in points

static float ease(float x) { x = saturate(x); return x < .5 ? 4 * x * x * x : 1 - pow(2 - 2 * x, 3) / 2; }

// A strip of columns. `across` and `down` are places on the page in points, so corners and shadow keep their shape.
vertex Point sheetV(uint id [[vertex_id]], constant Uniforms &u [[buffer(0)]]) {
  float s = float(id / 2) / float(columns - 1), v = float(id & 1);
  float2 size = u.page.zw, to = u.slot.xy + u.slot.zw * .5;
  Point o;
  o.across = mix(-margin, size.x + margin, s);
  float w = saturate(o.across / size.x);
  o.form = ease(u.t / .55);                             // first the sides draw in,
  float slide = ease((u.t - .12 - .22 * w) / .66);      // then the sheet follows, nearest side first
  float x = mix(u.page.x + o.across, to.x, slide);
  float near = smoothstep(0.0, 1.0, saturate((u.page.x + size.x - x) / (u.page.x + size.x - to.x))) * o.form;
  float top = mix(u.page.y, u.slot.y, near), bottom = mix(u.page.y + size.y, u.slot.y + u.slot.w, near);
  float scale = max((bottom - top) / size.y, .001);
  o.height = scale;
  o.down = mix(-margin, size.y + margin, v);
  float y = top + o.down * scale;
  o.at = float4(x / u.view.x * 2 - 1, 1 - y / u.view.y * 2, 0, 1);
  return o;
}

fragment float4 sheetF(Point p [[stage_in]], constant Uniforms &u [[buffer(0)]], texture2d<float> page [[texture(0)]]) {
  constexpr sampler s(filter::linear, mip_filter::linear, address::clamp_to_edge, max_anisotropy(8));
  float2 at = float2(p.across, p.down), half_size = u.page.zw * .5;
  float2 q = abs(at - half_size) - half_size + u.radius;
  float d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - u.radius; // distance to the rounded edge
  float inside = saturate(.5 - d / max(fwidth(d), 1e-4));
  float shadow = .22 * p.form * exp(-max(d, 0.0) / 11) * smoothstep(margin, margin * .5, d);
  float gone = 1 - smoothstep(.9, 1.0, u.t);
  float3 c = page.sample(s, at / u.page.zw).rgb;
  float a = inside + shadow * (1 - inside);
  return float4(c * inside, a) * gone;
}
