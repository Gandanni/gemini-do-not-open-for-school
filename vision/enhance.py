"""Local image preprocessing and CnOCR line recognition. Never downloads weights."""
from pathlib import Path
from itertools import groupby
import os, sys, json
from PIL import Image, ImageOps

def read_lines(im):
    import numpy as np
    import onnxruntime as ort
    import importlib.util
    labels=Path(importlib.util.find_spec('cnocr').origin).with_name('label_cn.txt').read_text('utf8').splitlines()
    model=next((Path(os.environ['APPDATA'])/'cnocr/2.3/densenet_lite_136-gru').glob('*.onnx'))
    opts=ort.SessionOptions()
    opts.intra_op_num_threads=2
    opts.inter_op_num_threads=1
    sess=ort.InferenceSession(str(model),opts,providers=['CPUExecutionProvider'])
    a=np.asarray(im)
    ink=a<190
    rows=np.where(ink.sum(axis=1)>=2)[0]
    lines=[]
    for band in np.split(rows,np.where(np.diff(rows)>2)[0]+1):
        if not len(band): continue
        y,b=int(band[0]),int(band[-1])+1
        h=b-y
        if not 5<=h<=150: continue
        xx=np.where(ink[y:b].any(axis=0))[0]
        l,r=int(xx[0]),int(xx[-1])+1
        if r-l<h or r-l>55*h or ink[y:b,l:r].mean()>.60:continue
        pad=max(1,round(h*.15))
        line=ImageOps.expand(im.crop((l,y,r,b)),pad,255)
        w=max(16,round(32*line.width/line.height))
        arr=np.asarray(line.resize((w,32),Image.Resampling.LANCZOS),dtype=np.float32)[None,None]/255
        logits,lengths=sess.run(None,{'x':arr,'input_lengths':np.array([w],dtype=np.int64)})
        scores=logits[0,:int(lengths[0])]
        if scores.shape[-1]!=len(labels)+1:raise ValueError('vocabulary mismatch')
        best=scores.argmax(-1)
        word=''.join(labels[k] for k,_ in groupby(best) if k<len(labels)).replace('<space>',' ').strip()
        if word:lines.append(word)
        if len(lines)>=12:break
    return '\n'.join(lines)[:1100]

def process(path,out):
    with Image.open(path) as src:
        if max(src.size)>2560: raise ValueError('size limit')
        im=src.convert('L')
    lo,hi=im.getextrema()
    if hi==lo:return dict(status='uniform')
    im=ImageOps.autocontrast(im)
    if im.resize((1,1)).getpixel((0,0))<128:im=ImageOps.invert(im)
    scale=min(3,3200/max(im.size), (5200000/(im.width*im.height))**.5)
    if scale>1.1: enhanced=im.resize(tuple(round(v*scale) for v in im.size),Image.Resampling.LANCZOS)
    else:enhanced=im
    enhanced.save(out)
    try:return dict(status='ok',cn=read_lines(im))
    except Exception as e:return dict(status=type(e).__name__,cn='')
if __name__=='__main__':
    print(json.dumps(process(os.environ['GB_VISION_IMAGE'],os.environ['GB_OCR_OUT'])))
