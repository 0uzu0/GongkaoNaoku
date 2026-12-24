# -*- coding: utf-8 -*-
"""Check every tracked text file for GBK-mojibake damage."""
import os
import re

BASE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SKIP_DIRS = {'.git', 'node_modules', 'ops', 'docs', '.venv', '__pycache__', 'data', 'db'}
CJK = re.compile(r'[\u4e00-\u9fff]')

report = []
for dirpath, dirnames, filenames in os.walk(BASE):
    dirnames[:] = [d for d in dirnames if d not in SKIP_DIRS and not d.startswith('.')]
    for fn in filenames:
        if not fn.endswith(('.html', '.js', '.css', '.py', '.md', '.json', '.yml', '.yaml', '.txt', '.sh')):
            continue
        p = os.path.join(dirpath, fn)
        rel = os.path.relpath(p, BASE)
        try:
            raw = open(p, 'rb').read()
        except Exception:
            continue
        try:
            t = raw.decode('utf-8')
        except UnicodeDecodeError as e:
            report.append('%-50s NOT-UTF8  %s' % (rel, e))
            continue
        if '\ufffd' in t:
            report.append('%-50s HAS-U+FFFD (%d)' % (rel, t.count('\ufffd')))
        if raw.startswith(b'\xef\xbb\xbf'):
            report.append('%-50s HAS-BOM' % rel)
        # mojibake heuristics: rare CJK chars that come from GBK decoding of UTF-8
        moji = set('浠婃繘鎴戠幇璇敻€佹崟浠€鏄庣佷')
        hits = [c for c in t if c in moji]
        if len(hits) > 3:
            report.append('%-50s MOJIBAKE-SUSPECT (%d hits)' % (rel, len(hits)))

print('\n'.join(report) if report else 'CLEAN: no encoding damage found in tracked text files')
