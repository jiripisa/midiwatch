/// The shader is compiled when the app runs, as building `.metal` files needs the Metal Toolchain.
enum Shaders {
    static let vertexFunction = "rectVertex"
    static let fragmentFunction = "rectFragment"
    static let nameFragmentFunction = "nameFragment"

    /// One rounded rectangle for each instance, as a triangle strip of 4 vertices. `Instance` and
    /// `Uniforms` are laid out as `RectInstance` and `RollRenderer.Uniforms`. Colours are linear and
    /// premultiplied; the target encodes them as sRGB.
    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Instance {
        float2 origin;
        float2 size;
        float4 color;
        float4 parameters;  // corner radius, glow radius, glow strength, round corners (or the name)
        float4 bounds;      // of a glow
    };

    struct Uniforms {
        float2 size;   // of the scene, in points
        float scale;   // pixels per point
        float dim;
        float part;    // 0 the shape, 1 its glow, 2 a name
    };

    struct Corner {
        float4 position [[position]];
        float2 point;  // from the rectangle's centre
        float2 halfSize [[flat]];
        half4 color [[flat]];
        float radius [[flat]];
        float glowRadius [[flat]];
        float glowStrength [[flat]];
        float scale [[flat]];
        float part [[flat]];
        uint corners [[flat]];
    };

    vertex Corner rectVertex(uint vertexID [[vertex_id]], uint instanceID [[instance_id]],
                             const device Instance *instances [[buffer(0)]],
                             constant Uniforms &uniforms [[buffer(1)]]) {
        Instance instance = instances[instanceID];
        float2 halfSize = instance.size / 2;
        float2 side = float2(vertexID & 1 ? 1 : -1, vertexID & 2 ? 1 : -1);
        // Room for the glow, or a pixel for the smooth edge.
        float room = uniforms.part == 2 ? 0 : uniforms.part > 0 ? instance.parameters.y : 1 / uniforms.scale;
        float2 middle = instance.origin + halfSize;
        float2 point = side * (halfSize + room);
        if (uniforms.part == 1) point = clamp(middle + point, instance.bounds.xy, instance.bounds.zw) - middle;
        float2 place = (middle + point) / uniforms.size;

        Corner corner;
        corner.position = float4(place.x * 2 - 1, 1 - place.y * 2, 0, 1);
        corner.point = point;
        corner.halfSize = halfSize;
        corner.color = half4(float4(instance.color.rgb * uniforms.dim, instance.color.a));
        corner.radius = min(instance.parameters.x, min(halfSize.x, halfSize.y));
        corner.glowRadius = instance.parameters.y;
        corner.glowStrength = instance.parameters.z;
        corner.scale = uniforms.scale;
        corner.part = uniforms.part;
        corner.corners = uint(instance.parameters.w);
        return corner;
    }

    fragment half4 rectFragment(Corner corner [[stage_in]]) {
        // The distance to the edge, negative inside.
        uint nearest = (corner.point.x > 0 ? 1 : 0) + (corner.point.y > 0 ? 2 : 0);
        float radius = corner.corners >> nearest & 1 ? corner.radius : 0;
        float2 q = abs(corner.point) - corner.halfSize + radius;
        float distance = length(max(q, 0)) + min(max(q.x, q.y), 0.0f) - radius;
        half coverage = saturate(0.5f - distance * corner.scale);
        if (corner.part == 0) return corner.color * coverage;
        if (corner.glowRadius <= 0) return 0;
        half fade = saturate(1 - max(distance, 0.0f) / corner.glowRadius);
        // Light: without opacity it adds to what is there.
        return half4(corner.color.rgb * (half(corner.glowStrength) * fade * fade * fade), 0);
    }

    // The names are side by side in the texture, a pixel of it for one of the target.
    fragment half4 nameFragment(Corner corner [[stage_in]], texture2d<half> names [[texture(0)]]) {
        float2 pixel = (corner.point + corner.halfSize) * corner.scale;
        pixel.x += corner.corners * 2 * corner.halfSize.x * corner.scale;
        return corner.color * names.read(uint2(pixel)).r;
    }
    """
}
