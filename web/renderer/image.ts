export type Asset = {
  name: string;
  bytes: Uint8Array<ArrayBuffer>;
  mime: "image/png" | "image/jpeg";
  width: number;
  height: number;
};

function requireImage(condition: unknown): asserts condition {
  if (!condition) throw new Error("图片损坏、尺寸超限或格式不支持，请使用单张 PNG 或 JPEG。");
}

function unpack(value: unknown) {
  if (typeof value !== "string" || !value.length || value.length > 11184812 ||
      value.length % 4 !== 0 || /[^A-Za-z0-9+/=]/.test(value)) {
    throw new Error("图片须为标准 Base64 编码，单张不能超过 8 MiB。");
  }
  try {
    const raw = atob(value);
    if (raw.length > 8 * 1024 * 1024 || btoa(raw) !== value) throw new Error();
    const bytes = new Uint8Array(raw.length);
    for (let i = 0; i < raw.length; i++) bytes[i] = raw.charCodeAt(i);
    return bytes;
  } catch {
    throw new Error("图片 Base64 编码有误或超过 8 MiB。");
  }
}

const crcTable = Uint32Array.from({ length: 256 }, (_, n) => {
  for (let i = 0; i < 8; i++) n = (n >>> 1) ^ (n & 1 ? 0xedb88320 : 0);
  return n;
});

function crc32(bytes: Uint8Array, start: number, end: number) {
  let n = 0xffffffff;
  for (let i = start; i < end; i++) n = (n >>> 8) ^ crcTable[(n ^ bytes[i]) & 255];
  return (n ^ 0xffffffff) >>> 0;
}

function dimensions(width: number, height: number) {
  requireImage(width && height && width <= 8192 && height <= 8192 && width * height <= 24000000);
  return { width, height };
}

function orientation(tiff: DataView) {
  const le = tiff.getUint16(0) === 0x4949;
  requireImage((le || tiff.getUint16(0) === 0x4d4d) && tiff.getUint16(2, le) === 42);
  const directory = tiff.getUint32(4, le);
  const count = tiff.getUint16(directory, le);
  requireImage(directory + 2 + count * 12 <= tiff.byteLength);
  for (let i = 0; i < count; i++) {
    const at = directory + 2 + i * 12;
    if (tiff.getUint16(at, le) === 0x112) {
      requireImage(tiff.getUint16(at + 2, le) === 3 && tiff.getUint32(at + 4, le) === 1);
      const value = tiff.getUint16(at + 8, le);
      requireImage(value >= 1 && value <= 8);
      return value;
    }
  }
  return 1;
}

// Synchronous Node upload check, with an exact upper bound including Adam7
// scanline filters. The client decodes each image in the browser before use.
function scanlines(data: Uint8Array, width: number, height: number, bits: number, adam7: boolean) {
  requireImage(data.length >= 6 && (data[0] & 15) === 8 && data[0] < 128 &&
    !(data[1] & 32) && (data[0] * 256 + data[1]) % 31 === 0);
  if (typeof window !== "undefined" || typeof process === "undefined" || !process.getBuiltinModule) return;
  const passes = adam7 ? [
    [0,0,8,8], [4,0,8,8], [0,4,4,8], [2,0,4,4], [0,2,2,4], [1,0,2,2], [0,1,1,2],
  ] : [[0,0,1,1]];
  const rows: number[] = [];
  let size = 0;
  for (const [x, y, dx, dy] of passes) {
    if (width <= x || height <= y) continue;
    const stride = 1 + Math.ceil(Math.ceil((width - x) / dx) * bits / 8);
    for (let row = y; row < height; row += dy) {
      rows.push(size);
      size += stride;
    }
  }
  const zlib = process.getBuiltinModule("node:zlib");
  const result = zlib.inflateSync(data, { maxOutputLength: size, info: true }) as unknown as {
    buffer: Uint8Array; engine: { bytesWritten: number };
  };
  requireImage(result.buffer.length === size && result.engine.bytesWritten === data.length);
  requireImage(rows.every(offset => result.buffer[offset] <= 4));
}

function png(bytes: Uint8Array, view: DataView) {
  requireImage(view.getUint32(4) === 0x0d0a1a0a);
  const { width, height } = dimensions(view.getUint32(16), view.getUint32(20));
  const depth = bytes[24], color = bytes[25];
  const channels = [1, 0, 3, 1, 2, 0, 4][color];
  requireImage(channels && (depth === 8 || (depth === 16 && color !== 3) ||
    ([1, 2, 4].includes(depth) && (color === 0 || color === 3))));
  requireImage(!bytes[26] && !bytes[27] && bytes[28] <= 1);
  const compressed = new Uint8Array(bytes.length);
  let used = 0, palette = false, ended = false, exif = false, rotate = 1;
  for (let i = 8; i + 12 <= bytes.length;) {
    const length = view.getUint32(i), start = i + 8, end = start + length;
    requireImage(end + 4 <= bytes.length && crc32(bytes, i + 4, end) === view.getUint32(end));
    const type = String.fromCharCode(...bytes.subarray(i + 4, start));
    requireImage(/^[A-Za-z]{2}[A-Z][A-Za-z]$/.test(type) && (i !== 8 || type === "IHDR"));
    if (type !== "IDAT" && used) ended = true;
    switch (type) {
      case "IHDR": requireImage(i === 8 && length === 13); break;
      case "PLTE":
        requireImage(!palette && !used && color !== 0 && color !== 4 && length > 0 && length % 3 === 0 &&
          length <= (color === 3 ? 3 * 2 ** depth : 768));
        palette = true;
        break;
      case "IDAT":
        requireImage(!ended && (color !== 3 || palette));
        compressed.set(bytes.subarray(start, end), used);
        used += length;
        break;
      case "eXIf":
        requireImage(!exif);
        exif = true;
        rotate = orientation(new DataView(bytes.buffer, bytes.byteOffset + start, length));
        break;
      case "IEND":
        requireImage(length === 0 && end + 4 === bytes.length);
        scanlines(compressed.subarray(0, used), width, height, channels * depth, bytes[28] === 1);
        return rotate >= 5 ? { width: height, height: width } : { width, height };
      default:
        requireImage((bytes[i + 4] & 32) && !["acTL", "fcTL", "fdAT"].includes(type));
    }
    i = end + 4;
  }
  throw new Error("PNG 文件不完整。");
}

// Walk JPEG markers and entropy segments, including progressive scans. Never
// infer format from a user-supplied filename or accept URLs as image sources.
function jpeg(bytes: Uint8Array, view: DataView) {
  requireImage(view.getUint16(0) === 0xffd8);
  let size: ReturnType<typeof dimensions> | undefined;
  let scanned = false, quantized = false, huffman = false;
  for (let i = 2; i < bytes.length;) {
    requireImage(bytes[i++] === 255);
    while (bytes[i] === 255) i++;
    const marker = bytes[i++];
    if (marker === 0xd9) {
      requireImage(size && scanned && quantized && huffman && i === bytes.length);
      return size;
    }
    const len = view.getUint16(i), end = i + len;
    requireImage(len >= 2 && end <= bytes.length);
    if ([0xc0, 0xc1, 0xc2].includes(marker)) {
      requireImage(!size && bytes[i + 2] === 8 && [1,3,4].includes(bytes[i + 7]) && len === 8 + bytes[i + 7] * 3);
      size = dimensions(view.getUint16(i + 5), view.getUint16(i + 3));
    } else if (marker === 0xda) {
      requireImage(size && bytes[i + 2] && len === 6 + bytes[i + 2] * 2);
      scanned = true;
      i = end;
      while (i < bytes.length) {
        if (bytes[i] !== 255) i++;
        else if (bytes[i + 1] === 0 || (bytes[i + 1] >= 0xd0 && bytes[i + 1] <= 0xd7)) i += 2;
        else break;
      }
      requireImage(i > end);
      continue;
    } else if (marker === 0xdb) {
      requireImage(len >= 67);
      quantized = true;
    } else if (marker === 0xc4) {
      requireImage(len >= 20);
      huffman = true;
    } else {
      requireImage((marker >= 0xe0 && marker <= 0xef) || marker === 0xfe || (marker === 0xdd && len === 4));
    }
    i = end;
  }
  throw new Error("JPEG 文件不完整。");
}

export function inspectImage(name: string, value: unknown, sequence: boolean): Asset {
  const bytes = unpack(value);
  const view = new DataView(bytes.buffer);
  try {
    if (view.getUint32(0) === 0x89504e47) return { name, bytes, mime: "image/png", ...png(bytes, view) };
    if (!sequence) return { name, bytes, mime: "image/jpeg", ...jpeg(bytes, view) };
  } catch {
    throw new Error("图片损坏、尺寸超限或格式不支持。请检查 PNG 或 JPEG 文件。");
  }
  throw new Error("序列帧仅支持单帧 PNG 图片。");
}
