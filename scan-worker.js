// Background barcode reader for the scanner: zxing-cpp (WebAssembly) plus the glare steps in scan-core.js.
importScripts("scan/zxing-3.1.8/zxing-reader.js","scan-core.js");
ZXingWASM.setZXingModuleOverrides({locateFile:p=>new URL("scan/zxing-3.1.8/"+p,self.location.href).href});
const ready=ZXingWASM.prepareZXingModule({fireImmediately:true});
const st={};
self.onmessage=async e=>{
  const {id,w,h,buf,level}=e.data;
  try{await ready;const r=await ScanCore.readFrame(new ImageData(new Uint8ClampedArray(buf),w,h),level||"fast",st);self.postMessage({id,r})}
  catch(err){self.postMessage({id,err:String((err&&err.message)||err)})}
};
