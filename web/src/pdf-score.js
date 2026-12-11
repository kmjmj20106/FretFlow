const directory="/vendor/pdf/";
export const MAX_PDF_BYTES=24*1024*1024;

export async function openPDF(blob) {
  if (blob.size>MAX_PDF_BYTES) throw Error("24MB 이하의 PDF 악보를 선택하세요.");
  const pdf=await import("/vendor/pdf/pdf.min.mjs");
  pdf.GlobalWorkerOptions.workerSrc=directory+"pdf.worker.min.mjs";
  const task=pdf.getDocument({data:await blob.arrayBuffer(),cMapUrl:directory+"cmaps/",
    standardFontDataUrl:directory+"standard_fonts/",wasmUrl:directory+"wasm/",enableXfa:false});
  try {
    const document=await task.promise;
    if (document.numPages>100) throw Error("100쪽 이하의 악보를 선택하세요.");
    return document;
  } catch (error) {
    await task.destroy().catch(()=>{});
    throw error;
  }
}

export async function paintPDF(document, number) {
  const page=await document.getPage(number);
  const viewport=page.getViewport({scale:1.55});
  const canvas=window.document.createElement("canvas");
  canvas.width=Math.ceil(viewport.width);
  canvas.height=Math.ceil(viewport.height);
  canvas.setAttribute("role","img");
  canvas.setAttribute("aria-label",number+"쪽 악보");
  await page.render({canvas,viewport,annotationMode:0,background:"white"}).promise;
  return canvas;
}
