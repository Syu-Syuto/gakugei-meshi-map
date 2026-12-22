import test from 'node:test';
import assert from 'node:assert/strict';
import {stripJpegMetadata} from '../src/photos.js';
test('JPEG metadata, comments and trailing bytes removed across scans',async()=>{
 const scan=[255,218,0,2,10,255,0,255,210,20];
 const out=stripJpegMetadata(Uint8Array.from([255,216,255,225,0,6,69,120,105,102,...scan,255,254,0,3,11,...scan,255,217,99]));
 assert.deepEqual([...new Uint8Array(await out.arrayBuffer())],[255,216,...scan,...scan,255,217]);
 assert.throws(()=>stripJpegMetadata(Uint8Array.of(255,216,255,225,255,255)));
});
