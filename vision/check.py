"""Local command for project images, also usable before the next bridge restart."""
from pathlib import Path
import sys, json
from gemini_bridge.files import image_result, MAX_IMAGE_BYTES
if __name__=='__main__':
    sys.stdout.reconfigure(encoding='utf-8')
    path=Path(sys.argv[1]).resolve(strict=True)
    if not path.is_relative_to(Path.cwd().resolve()):raise ValueError('Expected an image under the current project directory')
    evidence=json.loads(image_result(path,MAX_IMAGE_BYTES,visual=True)[0])['local_vision']
    print(json.dumps(evidence,ensure_ascii=False))
    sys.exit(0 if evidence.get('qwen3_vl_4b_status')=='ok' else 2)
