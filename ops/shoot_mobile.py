# -*- coding: utf-8 -*-
"""手机视口回归：390x844，检查总览面板新布局（热力图侧栏/模块卡/掌握度行）无横向溢出。"""
import os
import json
from playwright.sync_api import sync_playwright

BASE = os.environ.get("KG_BASE", "http://127.0.0.1:8399")
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "docs", "screenshots", "v3-20261224", "mobile")
CHROME = r"C:\Program Files\Google\Chrome\Application\chrome.exe"

out = {}
os.makedirs(OUT, exist_ok=True)
with sync_playwright() as p:
    browser = p.chromium.launch(headless=True, executable_path=CHROME,
                                args=["--no-sandbox", "--disable-dev-shm-usage"])
    for theme in ["A", "B", "C", "D"]:
        ctx = browser.new_context(viewport={"width": 390, "height": 844},
                                  device_scale_factor=1, is_mobile=True,
                                  has_touch=True)
        ctx.add_init_script("localStorage.setItem('kg_theme_v2', %s);" % json.dumps(theme))
        page = ctx.new_page()
        errs = []
        page.on("pageerror", lambda e: errs.append(str(e)))
        page.on("console", lambda m: errs.append("console." + m.type + ": " + m.text)
                if m.type == "error" else None)
        page.goto(BASE + "/", wait_until="networkidle", timeout=60000)
        page.wait_for_timeout(1200)
        if page.locator("#lg-guest").count():
            page.click("#lg-guest")
            page.wait_for_timeout(2500)
        page.wait_for_timeout(1200)
        page.screenshot(path=os.path.join(OUT, "m%s-dash.png" % theme), full_page=True)
        m = page.evaluate("""() => {
            const bad = [];
            document.querySelectorAll('*').forEach(el => {
                const r = el.getBoundingClientRect();
                if (r.width > 0 && r.right > window.innerWidth + 1) {
                    bad.push((el.tagName + '.' + (el.className || '')).slice(0, 60)
                             + ' right=' + Math.round(r.right));
                }
            });
            return {
                sw: document.documentElement.scrollWidth,
                cw: document.documentElement.clientWidth,
                overflow: document.documentElement.scrollWidth > document.documentElement.clientWidth + 1,
                bad: bad.slice(0, 12),
                heatCard: !!document.querySelector('.heat-card'),
                heatSide: !!document.querySelector('.heat-side'),
                modCard: !!document.querySelector('.mod-card'),
                modMeta: document.querySelectorAll('.mod-meta').length,
                accRow: document.querySelectorAll('.acc-row').length,
                hsp: !!document.querySelector('.hs-item'),
                mnav: !!document.querySelector('#mobile-nav')
            };
        }""")
        m["errors"] = errs
        out[theme] = m
        ctx.close()
    browser.close()

with open(os.path.join(OUT, "report.json"), "w", encoding="utf-8") as f:
    json.dump(out, f, ensure_ascii=False, indent=2)
print(json.dumps(out, ensure_ascii=False, indent=2))
