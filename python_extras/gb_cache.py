from pathlib import Path
import hashlib, time, json, sqlite3, os
import win32crypt

HOME=Path(os.environ["LOCALAPPDATA"])/"GeminiBridge"
DB=HOME/"vision"/"review-cache.sqlite"
TTL=3600
def cached_analysis(data, analyze):
    version=hashlib.sha256(b"batch1")
    for name in ('vision/ocr.ps1','vision/enhance.py','install/venv/Lib/site-packages/gemini_bridge/gb_vision.py'):
        version.update((HOME/name).read_bytes())
    key=version.hexdigest()+hashlib.sha256(data).hexdigest()
    now=time.time()
    try:
        with sqlite3.connect(DB,timeout=1) as db:
            db.execute("create table if not exists results(k text primary key,t real,v blob)")
            db.execute("delete from results where t<? or t>?",(now-TTL,now))
            row=db.execute("select v from results where k=?",(key,)).fetchone()
        if row:
            entry=json.loads(win32crypt.CryptUnprotectData(row[0],key.encode(),None,None,1)[1])
            if entry.get("sha256")==key[-64:]:return entry,True
    except Exception:pass
    result=analyze(data)
    if (result.get('qwen3_vl_4b_status')=='ok' and result.get('windows_ocr_status')=='ok'
        and '[识别异常]' not in result.get('windows_ocr','') and result.get('sha256')==key[-64:]):
        try:
            sealed=win32crypt.CryptProtectData(json.dumps(result).encode(),None,key.encode(),None,None,1)
            with sqlite3.connect(DB,timeout=1) as db:
                db.execute('insert or replace into results values(?,?,?)',(key,time.time(),sealed))
                db.execute('delete from results where k not in (select k from results order by t desc limit 128)')
        except Exception:pass
    return result,False
