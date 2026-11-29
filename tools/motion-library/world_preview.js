// Shared projection and radiance sampling for the offline world view.
const worldLighting = {
  profiles: {
    hillside: {path: '/ffxi/environment/hillside.hdr', sunStrength: 2.7, shadow: .33},
    overcast: {path: '/ffxi/environment/overcast.hdr', sunStrength: .38, shadow: .16},
  },
  distance: 4.8,
  glsl: `
    const float PI = 3.14159265359;
    vec2 latLong(vec3 d) {
      d = normalize(d);
      return vec2(atan(d.z, d.x) / (2.0 * PI) + .5, acos(clamp(d.y, -1.0, 1.0)) / PI);
    }
    vec3 fromView(vec3 p, vec2 yaw, vec2 pitch) {
      float z = pitch.x * p.z - pitch.y * p.y;
      return vec3(yaw.x * p.x + yaw.y * z, pitch.x * p.y + pitch.y * p.z, -yaw.y * p.x + yaw.x * z);
    }
    vec3 toneWorld(vec3 color, float exposure) {
      color = max(color * exposure, vec3(0.0));
      float high = max(max(color.r, color.g), color.b);
      return pow(color / (1.0 + .46 * high), vec3(1.0 / 2.2));
    }
  `,
};

// Poly Haven's Radiance assets use independent RLE channels for each scanline.
async function readWorldPanorama(path) {
  const response = await fetch(path);
  if (!response.ok) throw Error('The local lighting panorama could not be opened.');
  const data = new Uint8Array(await response.arrayBuffer());
  let offset = 0;
  let width = 0, height = 0;
  const decoder = new TextDecoder();
  while (offset < data.length) {
    const end = data.indexOf(10, offset);
    if (end < offset) break;
    const line = decoder.decode(data.subarray(offset, end)).trim();
    offset = end + 1;
    const dimensions = /^-Y (\d+) \+X (\d+)$/.exec(line);
    if (dimensions) {
      height = Number(dimensions[1]);
      width = Number(dimensions[2]);
      break;
    }
  }
  if (!width || width > 4096 || height * 2 !== width) throw Error('Unsupported panorama format.');
  const rgb = new Float32Array(width * height * 3);
  const scan = new Uint8Array(4 * width);
  const sky = [];
  let brightest = 0, brightestX = 0, brightestY = 0;
  for (let y = 0; y < height; y++) {
    if (data[offset++] !== 2 || data[offset++] !== 2 || (data[offset++] * 256 + data[offset++]) !== width) {
      throw Error('Invalid panorama scanline.');
    }
    for (let channel = 0; channel < 4; channel++) {
      const end = (channel + 1) * width;
      let i = channel * width;
      while (i < end) {
        const code = data[offset++];
        const count = code > 128 ? code - 128 : code;
        const consumed = code > 128 ? 1 : count;
        if (!count || i + count > end || offset + consumed > data.length) throw Error('Truncated panorama.');
        if (code > 128) scan.fill(data[offset], i, i + count);
        else scan.set(data.subarray(offset, offset + count), i);
        offset += consumed;
        i += count;
      }
    }
    for (let x = 0; x < width; x++) {
      const index = (y * width + x) * 3;
      const gain = scan[3 * width + x] ? 2 ** (scan[3 * width + x] - 136) : 0;
      for (let c = 0; c < 3; c++) rgb[index + c] = scan[c * width + x] * gain;
      if (y >= height / 2) continue;
      const light = .213 * rgb[index] + .715 * rgb[index + 1] + .072 * rgb[index + 2];
      if (x % 16 === 0 && y % 8 === 0) sky.push(light);
      if (light > brightest) {
        brightest = light;
        brightestX = x;
        brightestY = y;
      }
    }
  }
  sky.sort((a, b) => a - b);
  const exposure = .73 / Math.max(.001, sky[Math.floor(sky.length * .68)]);
  const phi = ((brightestX + .5) / width - .5) * 2 * Math.PI;
  const theta = (brightestY + .5) / height * Math.PI;
  const direction = [Math.sin(theta) * Math.cos(phi), Math.max(.20, Math.cos(theta)), Math.sin(theta) * Math.sin(phi)];
  const i = (brightestY * width + brightestX) * 3;
  const peak = Math.max(.001, rgb[i], rgb[i + 1], rgb[i + 2]);
  const sunColor = Array.from(rgb.subarray(i, i + 3), value => value / peak);
  return {width, height, rgb, exposure, direction, sunColor};
}

// RGB9_E5 retains linear HDR values and can be filtered in WebGL2.
function uploadWorldPanorama(gl, texture, panorama) {
  let {width, height, rgb} = panorama;
  gl.bindTexture(gl.TEXTURE_2D, texture);
  for (let level = 0; ; level++) {
    const packed = new Uint32Array(width * height);
    const scale = level ? 1 : panorama.exposure;
    for (let i = 0; i < packed.length; i++) {
      const j = i * 3;
      const r = Math.min(48, rgb[j] * scale), g = Math.min(48, rgb[j + 1] * scale), b = Math.min(48, rgb[j + 2] * scale);
      const peak = Math.max(r, g, b);
      if (peak < 1.53e-5) continue;
      let exponent = Math.max(-16, Math.floor(Math.log2(peak)) + 1);
      let factor = 2 ** (9 - exponent);
      if (Math.round(peak * factor) === 512) {
        exponent++;
        factor *= .5;
      }
      packed[i] = ((exponent + 15) << 27) | (Math.round(b * factor) << 18)
                | (Math.round(g * factor) << 9) | Math.round(r * factor);
    }
    gl.texImage2D(gl.TEXTURE_2D, level, gl.RGB9_E5, width, height, 0, gl.RGB, gl.UNSIGNED_INT_5_9_9_9_REV, packed);
    if (width === 1 && height === 1) break;
    const nextWidth = Math.max(width >> 1, 1), nextHeight = Math.max(height >> 1, 1);
    const next = new Float32Array(nextWidth * nextHeight * 3);
    for (let y = 0; y < nextHeight; y++) {
      for (let x = 0; x < nextWidth; x++) {
        const a = (2 * y * width + 2 * x) * 3;
        const b = a + (width > 1 ? 3 : 0);
        const row = height > 1 ? width * 3 : 0;
        const index = (y * nextWidth + x) * 3;
        for (let c = 0; c < 3; c++) {
          next[index + c] = scale * (rgb[a + c] + rgb[b + c] + rgb[a + row + c] + rgb[b + row + c]) * .25;
        }
      }
    }
    rgb = next;
    width = nextWidth;
    height = nextHeight;
  }
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.REPEAT);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
}

function createWorldBackground(gl, shaderBuilder) {
  const program = gl.createProgram();
  shaderBuilder(gl.VERTEX_SHADER, `#version 300 es
    out vec2 ndc;
    void main() {
      ndc = vec2(gl_VertexID == 1 ? 3.0 : -1.0, gl_VertexID == 2 ? 3.0 : -1.0);
      gl_Position = vec4(ndc, 0.999, 1.0);
    }
  `, program);
  shaderBuilder(gl.FRAGMENT_SHADER, `#version 300 es
    precision highp float;
    in vec2 ndc;
    uniform vec2 yaw, pitch, scale, pan;
    uniform float distance, pivotY, exposure;
    uniform sampler2D panorama;
    out vec4 pixel;
    ${worldLighting.glsl}
    void main() {
      vec3 ray = normalize(fromView(vec3((ndc - pan) / (scale * distance), -1.0), yaw, pitch));
      vec3 eye = fromView(vec3(0.0, 0.0, distance), yaw, pitch) + vec3(0.0, pivotY, 0.0);
      vec3 color = texture(panorama, latLong(ray)).rgb;
      if (ray.y < -0.001) {
        vec3 floorPoint = eye - (eye.y / ray.y) * ray;
        float contact = exp(-dot(floorPoint.xz * vec2(3.9, 5.1), floorPoint.xz * vec2(3.9, 5.1)));
        color *= 1.0 - .34 * contact;
      }
      pixel = vec4(toneWorld(color, exposure), 1.0);
    }
  `, program);
  gl.linkProgram(program);
  if (!gl.getProgramParameter(program, gl.LINK_STATUS)) throw Error(gl.getProgramInfoLog(program));
  const locations = Object.fromEntries(['yaw', 'pitch', 'scale', 'pan', 'distance', 'pivotY', 'exposure', 'panorama']
    .map(name => [name, gl.getUniformLocation(program, name)]));
  return (yaw, pitch, scale, pan, pivotY, exposure) => {
    gl.useProgram(program);
    gl.uniform2fv(locations.yaw, yaw);
    gl.uniform2fv(locations.pitch, pitch);
    gl.uniform2fv(locations.scale, scale);
    gl.uniform2fv(locations.pan, pan);
    gl.uniform1f(locations.distance, worldLighting.distance);
    gl.uniform1f(locations.pivotY, pivotY);
    gl.uniform1f(locations.exposure, exposure);
    gl.uniform1i(locations.panorama, 3);
    gl.disable(gl.DEPTH_TEST);
    gl.drawArrays(gl.TRIANGLES, 0, 3);
    gl.enable(gl.DEPTH_TEST);
  };
}

worldLighting.material = `
if (worldPass == 2) {
  pixel = vec4(.02, .025, .03, shadowOpacity);
  return;
}
if (worldPass == 1) {
  vec3 tint = useVertexTint ? vertexColor : vec3(1.0);
  vec3 base = pow(albedo.rgb, vec3(2.2)) * tint * shade;
  vec3 masks = hasSurface ? texture(surface, coordinates).rgb : vec3(0.0, .72, 1.0);
  float m = clamp(masks.r * finish.x, 0.0, 1.0);
  float r = clamp(masks.g * finish.y, .1, 1.0);
  vec3 n = normalize(fromView(normal, yaw, pitch));
  vec3 v = normalize(fromView(vec3(0.0, 0.0, worldDistance) - point, yaw, pitch));
  vec3 l = normalize(sun), h = normalize(v + l);
  float nl = max(dot(n, l), 0.0), nv = max(dot(n, v), .001);
  float nh = max(dot(n, h), 0.0), vh = max(dot(v, h), 0.0);
  vec3 f0 = mix(vec3(.035), base, m);
  vec3 f = f0 + (1.0 - f0) * pow(1.0 - vh, 5.0);
  float a2 = pow(r, 4.0);
  float d = a2 / (PI * pow(nh * nh * (a2 - 1.0) + 1.0, 2.0));
  float k = pow(r + 1.0, 2.0) / 8.0;
  float g = (nv / (nv * (1.0 - k) + k)) * (nl / (nl * (1.0 - k) + k));
  vec3 diffuseLight = (1.0 - f) * (1.0 - m) * base / PI;
  vec3 direct = (diffuseLight + d * g * f / max(4.0 * nv * nl, .005)) * nl * sunEnergy;
  vec3 reflection = min(textureLod(panorama, latLong(reflect(-v, n)), 3.4 + 6.2 * r).rgb, vec3(4.0));
  vec3 ambient = min(textureLod(panorama, latLong(n), 9.1).rgb, vec3(2.0));
  vec3 envF = f0 + (max(vec3(1.0 - r), f0) - f0) * pow(1.0 - nv, 5.0);
  vec3 indirect = base * (1.0 - m) * ambient * .7 + envF * reflection * .75;
  pixel = vec4(toneWorld(direct + indirect * mix(.57, 1.0, masks.b), exposure), 1.0);
  return;
}
`;
