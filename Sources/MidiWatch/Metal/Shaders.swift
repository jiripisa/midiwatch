/// The shader is compiled when the app runs, as building `.metal` files needs the Metal Toolchain.
enum Shaders {
    static let vertexFunction = "rectVertex"
    static let fragmentFunction = "rectFragment"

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
        float4 parameters;  // corner radius, glow radius, glow strength
    };

    struct Uniforms {
        float2 size;   // of the scene, in points
        float scale;   // pixels per point
        float dim;
        float part;    // 0 the shape, 1 its glow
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
    };

    vertex Corner rectVertex(uint vertexID [[vertex_id]], uint instanceID [[instance_id]],
                             const device Instance *instances [[buffer(0)]],
                             constant Uniforms &uniforms [[buffer(1)]]) {
        Instance instance = instances[instanceID];
        float2 halfSize = instance.size / 2;
        float2 side = float2(vertexID & 1 ? 1 : -1, vertexID & 2 ? 1 : -1);
        // Room for the glow, or a pixel for the smooth edge.
        float room = uniforms.part > 0 ? instance.parameters.y : 1 / uniforms.scale;
        float2 point = side * (halfSize + room);
        float2 place = (instance.origin + halfSize + point) / uniforms.size;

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
        return corner;
    }

    fragment half4 rectFragment(Corner corner [[stage_in]]) {
        // The distance to the edge, negative inside.
        float2 q = abs(corner.point) - corner.halfSize + corner.radius;
        float distance = length(max(q, 0)) + min(max(q.x, q.y), 0.0f) - corner.radius;
        half coverage = saturate(0.5f - distance * corner.scale);
        if (corner.part == 0) return corner.color * coverage;
        if (corner.glowRadius <= 0) return 0;
        half fade = saturate(1 - max(distance, 0.0f) / corner.glowRadius);
        // Light: without opacity it adds to what is there.
        return half4(corner.color.rgb * (half(corner.glowStrength) * fade * fade * fade), 0);
    }
    """
}
