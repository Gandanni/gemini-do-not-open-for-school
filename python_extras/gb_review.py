import json, sys, tempfile, hashlib
from pathlib import Path
import win32com.client as com

def report(**data):
    print(json.dumps(data, ensure_ascii=True), flush=True)

def batch_pages(src,digest,out,count,issues,layout_pages,image_pages):
    import os, re
    from PIL import Image
    home=Path(os.environ['LOCALAPPDATA'])/'GeminiBridge'
    sys.path.insert(0,str(home))
    sys.path.insert(0,str(home/'install/venv/Lib/site-packages'))
    from gb_cache import cached_analysis
    from gemini_bridge.gb_vision import analyze
    seen={}
    flags={k:list(v) for k,v in layout_pages.items()}
    for n in range(1,count+1):
        sha=hashlib.sha256((out/f'page-{n:03}.png').read_bytes()).digest()
        if sha in seen:flags.setdefault(n,[]).append('重复页='+str(seen[sha]))
        seen.setdefault(sha,n)
    candidates=sorted((image_pages|set(layout_pages)) & set(seen.values()),key=lambda n:(n not in layout_pages,n))
    selected=sorted(candidates[:4])
    info=dict(version='GB-Selective-1',page_count=count,review_dir=str(out),overview_pages=selected,
              other_image_pages=sorted(image_pages-set(selected)),layout_issues=len(issues),
              visual_status='skipped',cache_hits=0,model_calls=0)
    if selected:
        if len(selected)==1:
            data=(out/f'page-{selected[0]:03}.png').read_bytes()
        else:
            sheet=Image.new('RGB',(960,480 if len(selected)==2 else 960),'#dddddd')
            for i,n in enumerate(selected):
                with Image.open(out/f'page-{n:03}.png') as im:
                    im.thumbnail((474,474))
                    sheet.paste(im,(480*(i%2)+(480-im.width)//2,480*(i//2)+(480-im.height)//2))
            sheet.save(out/'overview.png')
            data=(out/'overview.png').read_bytes()
        try:
            e,hit=cached_analysis(data,analyze)
            info.update(cache_hits=int(hit),model_calls=int(not hit),visual_status=e.get('qwen3_vl_4b_status',e.get('status','error')))
            desc=e.get('qwen3_vl_4b','')
            info['untrusted_description']=' '.join(desc.split())[:380]
            risk=r'(?:截断|裁切|裁剪|遮挡|空白页|重叠|缺失|乱码)'
            negative=r'(?:没有|无|未见|不存在|未发现)(?:明显的?)?'+risk+r'(?:(?:或|和|、|及)'+risk+r')*'
            if '横条' in desc or '水平矩形条' in desc or re.search(risk,re.sub(negative,'',desc)):
                info['overview_warning']='概览有疑点，定位后仅补查关键页'
        except Exception as exc:
            info['visual_status']=type(exc).__name__
    if digest!=hashlib.sha256(src.read_bytes()).hexdigest():raise RuntimeError('Document changed during batch review')
    info.update(check_pages=sorted(flags),flags=flags,scope='全篇结构检查，概览按页码从左到右、从上到下，仅供筛查。未逐图核验内容。')
    (out/'review.json').write_text(json.dumps(info,ensure_ascii=False,indent=2),'utf8')
    for key in ('other_image_pages','check_pages'):
        if len(info[key])>12:info[key]=info[key][:12]+['详见 review.json']
    if len(flags)>6:info['flags']='见 review.json'
    print(json.dumps(info,ensure_ascii=False),flush=True)
    return 2 if issues or flags or info.get('overview_warning') or (selected and info['visual_status']!='ok') else 0

def word(src,batch=False):
    import pymupdf
    from PIL import Image
    src = src.resolve(strict=True)
    if src.suffix.lower() != ".docx":
        raise ValueError("Expected .docx")
    digest = hashlib.sha256(src.read_bytes()).hexdigest()
    out = Path(tempfile.mkdtemp(prefix="gb-review-",dir=src.parent))
    pdf = out / "preview.pdf"
    report(review_dir=str(out), source_sha256=digest)
    issues=[]
    layout_pages={}
    image_pages=set()
    import zipfile, xml.etree.ElementTree as ET
    with zipfile.ZipFile(src) as z:
        xml=ET.fromstring(z.read("word/document.xml"))
        for crop in xml.iter("{http://schemas.openxmlformats.org/drawingml/2006/main}srcRect"):
            if any(v not in ("0", "0%") for v in crop.attrib.values()):
                issues.append("crop")
                report(crop_to_review=crop.attrib)
    app=com.DispatchEx("Word.Application")
    doc=None
    try:
        app.Visible=False
        app.DisplayAlerts=0
        app.AutomationSecurity=3
        old_links=app.Options.UpdateLinksAtOpen
        app.Options.UpdateLinksAtOpen=False
        doc=app.Documents.Open(str(src),ReadOnly=True,AddToRecentFiles=False,ConfirmConversions=False,Visible=False)
        doc.Repaginate()
        report(inline=doc.InlineShapes.Count,floating=doc.Shapes.Count)
        for i in range(1,doc.InlineShapes.Count+1):
            shape=doc.InlineShapes.Item(i)
            r=shape.Range
            image_pages.add(int(r.Information(3)))
            pf=r.ParagraphFormat
            h,w=shape.Height,shape.Width
            flags=[]
            if pf.LineSpacingRule==4 and pf.LineSpacing<h:
                flags.append("exact_line_lower_than_picture")
            if h>0 and w/h>10:
                flags.append("very_wide_strip")
            if r.Information(12):
                row=r.Cells.Item(1)
                if row.HeightRule==2 and row.Height<h:
                    flags.append("fixed_cell_lower_than_picture")
            if flags:
                issues.append(i)
                layout_pages.setdefault(int(r.Information(3)),[]).extend(flags)
                report(picture=i,page=r.Information(3),width_pt=w,height_pt=h,flags=flags)
        doc.ExportAsFixedFormat(str(pdf),17)
    finally:
        try:
            if doc is not None: doc.Close(0)
        finally:
            try:
                if "old_links" in locals(): app.Options.UpdateLinksAtOpen=old_links
            finally: app.Quit(0)
    with pymupdf.open(pdf) as pages:
        if not len(pages): raise ValueError("Empty preview")
        for i,p in enumerate(pages,1):
            if batch and p.get_image_info():image_pages.add(i)
            pix=p.get_pixmap(matrix=pymupdf.Matrix(1600/max(p.rect.width,p.rect.height),1600/max(p.rect.width,p.rect.height)),alpha=False)
            img=Image.frombytes("RGB",(pix.width,pix.height),pix.samples)
            img.save(out/f"page-{i:03}.png")
        if batch:
            return batch_pages(src,digest,out,len(pages),issues,layout_pages,image_pages)
        report(pages=len(pages),files="page-001.png ...",warnings=len(issues),visual_review="REQUIRED")
    if digest!=hashlib.sha256(src.read_bytes()).hexdigest():
        raise RuntimeError("Document changed during inspection")
    return 2 if issues else 0

def get(obj,name,*args):
    fn=getattr(obj,name)
    if args or type(fn).__name__ in ("method","function"):
        return fn(*args)
    return fn

def cad(src):
    import os
    app=com.GetActiveObject("SldWorks.Application")
    doc=app.ActiveDoc
    if doc is None or os.path.normcase(get(doc,"GetPathName"))!=os.path.normcase(str(src.resolve(strict=True))):
        raise RuntimeError("Open the requested saved model as the active document first")
    report(file=src.name,unsaved=bool(get(doc,"GetSaveFlag")),geometry_and_mates="UNVERIFIED")
    if src.suffix.lower()==".sldprt":
        box=get(doc,"GetPartBox",True)
        report(approx_box_mm=[round(x*1000,4) for x in box])
    elif src.suffix.lower()==".sldasm":
        components=get(doc,"GetComponents",True) or ()
        report(top_level_count=len(components))
        if not components: raise RuntimeError("No top-level components")
        for c in components:
            t=c.Transform2
            report(component=c.Name2,fixed=bool(get(c,"IsFixed")),suppressed=bool(get(c,"IsSuppressed")),
                   origin_mm=[round(x*1000,4) for x in t.ArrayData[9:12]] if t is not None else None)
    else: raise ValueError("Expected .sldasm or .sldprt")
    return 0

if __name__=="__main__":
    mode,path=sys.argv[1:]
    if mode=="word-batch":
        sys.stdout.reconfigure(encoding="utf-8")
        sys.exit(word(Path(path),True))
    sys.exit({"word":word,"cad":cad}[mode](Path(path)))

