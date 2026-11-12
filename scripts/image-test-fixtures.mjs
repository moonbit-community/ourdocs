import { deflateSync, inflateSync } from 'node:zlib';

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

// Inspect rendered screenshots rather than source pixels: text highlights can
// obscure a successfully loaded <img> without changing its natural dimensions.
export function pngPixelSamples(bytes) {
  const width=bytes.readUInt32BE(16),height=bytes.readUInt32BE(20),type=bytes[25];
  if(bytes[24]!==8||![2,6].includes(type))throw new Error('Expected RGB/RGBA screenshot');
  const channels=type===6?4:3,chunks=[];
  for(let offset=8;offset<bytes.length;){const length=bytes.readUInt32BE(offset);if(bytes.toString('ascii',offset+4,offset+8)==='IDAT')chunks.push(bytes.subarray(offset+8,offset+8+length));offset+=length+12;}
  const packed=inflateSync(Buffer.concat(chunks)),stride=width*channels,pixels=Buffer.alloc(height*stride);
  function paeth(a,b,c){const p=a+b-c,da=Math.abs(p-a),db=Math.abs(p-b),dc=Math.abs(p-c);return da<=db&&da<=dc?a:db<=dc?b:c;}
  for(let y=0;y<height;y++)for(let x=0;x<stride;x++){
    const index=y*stride+x,filter=packed[y*(stride+1)],left=x>=channels?pixels[index-channels]:0,up=y?pixels[index-stride]:0,corner=y&&x>=channels?pixels[index-stride-channels]:0;
    const prediction=[0,left,up,Math.floor((left+up)/2),paeth(left,up,corner)][filter];
    if(prediction===undefined)throw new Error('Unknown PNG filter');
    pixels[index]=(packed[y*(stride+1)+1+x]+prediction)&255;
  }
  return [[.185,.5],[.505,.5],[.825,.5],[.5,.88]].map(([x,y])=>{
    const offset=(Math.floor(y*height)*width+Math.floor(x*width))*channels;
    return [...pixels.subarray(offset,offset+3)];
  });
}

export const webpFixtures = [
  Buffer.from('UklGRioAAABXRUJQVlA4IB4AAABwAQCdASoBAAEAAUAmJZwCdAFAAAD+/JJK6d8AAAA=', 'base64'),
  Buffer.from('UklGRh4AAABXRUJQVlA4TBEAAAAvAAAAAAdQ/Na3v/+BiOh/AAA=', 'base64'),
];
