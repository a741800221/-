# -*- coding: utf-8 -*-
"""用 RapidOCR(PP-OCR ONNX) 跑真机源图,验证认字率能否救回 ML Kit 丢的字。
重点:广发远见的 C、以及 ML Kit 认错/漏的名字。"""
import sys, io, os
sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8')

from rapidocr_onnxruntime import RapidOCR
engine = RapidOCR()

IMG_DIR = r'D:\fund-app-new\test\fixtures\ocr\source_images'
imgs = ['3bb9de3ae13f15e4255b8325a7eefd7f.jpg', 'wechat_20260521103815_195_25.jpg',
        '7-06.jpg', '7-06-2.jpg', '08_163_25.jpg']

# ML Kit 已知翻车点(来自几何解析 dump)
CHECK = ['广发远见', '光伏', '细分', '电网', '产业先']

for name in imgs:
    path = os.path.join(IMG_DIR, name)
    if not os.path.exists(path):
        print(f'!! 缺图 {name}'); continue
    result, elapse = engine(path)
    print(f'\n===== {name}  识别 {len(result) if result else 0} 块 =====')
    if not result:
        print('  (空)'); continue
    # 名字列:x 靠左的块(取每块左上角 x)
    rows = []
    for box, text, score in result:
        x = min(p[0] for p in box); y = min(p[1] for p in box)
        try: score = float(score)
        except: score = -1.0
        rows.append((y, x, text, score))
    rows.sort()
    # 打印含关键词的行 + 其上下文,重点看 广发远见 有没有 C
    for i,(y,x,t,s) in enumerate(rows):
        if any(k in t for k in CHECK):
            print(f'  [{s:.2f}] x={int(x):4d} "{t}"')
    # 广发远见专项:找到它,看同块或紧邻块有没有 C
    for i,(y,x,t,s) in enumerate(rows):
        if '广发远见' in t:
            tail = t.split('广发远见')[-1]
            hasC = 'C' in t or 'c' in t
            print(f'  >> 广发远见块="{t}"  自带C={hasC}')
