#version 450
// Progressive, uniform scanline variant of vi_scale.frag.
// glslc -O --target-env=vulkan1.1 -mfmt=c vi_uniform.frag -o vi_uniform.inc
#extension GL_EXT_samplerless_texture_functions : require
#include "vi_status.h"

layout(set = 0, binding = 0) uniform utexture2DArray pixels;
layout(set = 1, binding = 0) uniform utextureBuffer gamma_lut;
layout(location = 0) out vec4 result;
layout(constant_id = 2) const bool vertical_filter = true;
layout(push_constant, std430) uniform Transform
{
    ivec2 origin;
    ivec2 step_size;
} transform;

uvec3 interpolate_vi(uvec3 a, uvec3 b, uint weight)
{
    return (a + (((b - a) * weight + 16u) >> 5u)) & 255u;
}

void main()
{
    ivec2 p = transform.origin + ivec2(gl_FragCoord.xy) * transform.step_size;
    ivec3 src = ivec3(p >> 10, 0);
    uvec3 left = texelFetch(pixels, src, 0).rgb;
    if (SCALE_AA)
    {
        uvec3 right = texelFetchOffset(pixels, src, 0, ivec2(1, 0)).rgb;
        // Preserve VI's vertical-first rounding. Integer rows need no second tap.
        if (vertical_filter)
        {
            uint fy = uint(p.y >> 5) & 31u;
            left = interpolate_vi(left, texelFetchOffset(pixels, src, 0, ivec2(0, 1)).rgb, fy);
            right = interpolate_vi(right, texelFetchOffset(pixels, src, 0, ivec2(1, 1)).rgb, fy);
        }
        left = interpolate_vi(left, right, uint(p.x >> 5) & 31u);
    }
    if (GAMMA_ENABLE)
        left = uvec3(texelFetch(gamma_lut, int(left.r)).r,
                     texelFetch(gamma_lut, int(left.g)).r,
                     texelFetch(gamma_lut, int(left.b)).r);
    result = vec4(vec3(left) / 255.0, 1.0);
}
