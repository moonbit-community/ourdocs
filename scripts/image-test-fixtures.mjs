import { deflateSync } from 'node:zlib';

// Deterministic PNG fixtures exercise the real decoder without checked-in media.
function crc32(bytes) {
  let crc = 0xffffffff;
  for (const byte of bytes) {
    crc ^= byte;
    for (let bit = 0; bit < 8; bit++) crc = (crc >>> 1) ^ ((crc & 1) ? 0xedb88320 : 0);
  }
  return (crc ^ 0xffffffff) >>> 0;
}
function chunk(name, bytes) {
  const type = Buffer.from(name), size = Buffer.alloc(4), crc = Buffer.alloc(4);
  size.writeUInt32BE(bytes.length); crc.writeUInt32BE(crc32(Buffer.concat([type, bytes])));
  return Buffer.concat([size, type, bytes, crc]);
}
export function imageHeader(width, height) {
  const header = Buffer.alloc(13); header.writeUInt32BE(width, 0); header.writeUInt32BE(height, 4); header[8] = 8; header[9] = 6;
  return chunk('IHDR', header);
}
export function testPng(width = 600, height = 240) {
  const pixels = Buffer.alloc(height * (width * 4 + 1));
  for (let y = 0; y < height; y++) for (let x = 0; x < width; x++) {
    const offset = y * (width * 4 + 1) + 1 + x * 4;
    const node = y > height * .27 && y < height * .73 && ((x > width * .08 && x < width * .29) || (x > width * .4 && x < width * .61) || (x > width * .72 && x < width * .93));
    const line = y > height * .48 && y < height * .52 && x > width * .2 && x < width * .85;
    const color = node ? [36, 91, 219] : line ? [150, 169, 207] : [245, 248, 253];
    pixels.set([...color, 255], offset);
  }
  return Buffer.concat([Buffer.from('89504e470d0a1a0a', 'hex'), imageHeader(width, height), chunk('tEXt', Buffer.from('Comment\0Fixture metadata')), chunk('IDAT', deflateSync(pixels)), chunk('IEND', Buffer.alloc(0))]);
}

export const webpFixtures = [
  Buffer.from('UklGRioAAABXRUJQVlA4IB4AAABwAQCdASoBAAEAAUAmJZwCdAFAAAD+/JJK6d8AAAA=', 'base64'),
  Buffer.from('UklGRh4AAABXRUJQVlA4TBEAAAAvAAAAAAdQ/Na3v/+BiOh/AAA=', 'base64'),
];
