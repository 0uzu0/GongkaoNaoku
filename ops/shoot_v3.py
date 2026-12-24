#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""视觉重做 v3 截图核对：以游客模式进入本地实例，逐主题截总览页，检查控制台错误与横向溢出。

只读页面 + 只创建游客账号，不写题库、不改 SRS 参数。
"""
import os, sys, json
from playwright.sync_api import sync_playwright

BASE = os.environ.get("KG_BASE", "http://127.0.0.1:8399")
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "docs", "screenshots", "v3-20261224", "desktop")
CHROME = r"C:\Program Files\Google\Chrome\Application\chrome.exe"

THEMES = ["A", "B", "C", "D"]
ROUTES = ["#/", "#/wrongbook", "#/stats", "#/study"]


def main():
    os.makedirs(OUT, exist_ok=True)
    report = {}
    with sync_playwright() as p:
        browser = p.chromium.launch(headless=True, executable_path=CHROME,
                                    args=["--no-sandbox", "--disable-dev-shm-usage"])
        for theme in THEMES:
            c = browser.new_context(viewport={"width": 1600, "height": 1100},
                                    device_scale_factor=1)
            c.add_init_script(
                "localStorage.setItem('kg_theme_v2', %s);" % json.dumps(theme))
            page = c.new_page()
            errs, http = [], []
            page.on("pageerror", lambda e: errs.append(str(e)))
            page.on("console", lambda m: errs.append("console." + m.type + ": " + m.text)
                    if m.type == "error" else None)
            page.on("response", lambda r: http.append("%d %s" % (r.status, r.url))
                    if r.status >= 400 and "/api/" in r.url else None)
            page.goto(BASE + "/", wait_until="networkidle", timeout=60000)
            page.wait_for_timeout(1200)

            # 游客模式进入（若已有登录态则跳过）
            if page.locator("#lg-guest").count():
                page.click("#lg-guest")
                page.wait_for_timeout(2500)
            page.wait_for_timeout(1200)

            entry = {"errors": errs, "http4xx": http}
            for route in ROUTES:
                page.evaluate("h=>{location.hash=h;window.dispatchEvent(new HashChangeEvent('hashchange'))}", route)
                page.wait_for_timeout(1600)
                name = "%s%s.png" % (theme, route.replace("#/", "-").replace("#", "").replace("/", "_") or "-dash")
                path = os.path.join(OUT, name)
                page.screenshot(path=path, full_page=(route == "#/"))
                m = page.evaluate("""() => ({
                    sw: document.documentElement.scrollWidth,
                    cw: document.documentElement.clientWidth,
                    overflow: document.documentElement.scrollWidth > document.documentElement.clientWidth + 1
                })""")
                entry[route] = {"overflow": m["overflow"], "sw": m["sw"], "cw": m["cw"]}
            report[theme] = entry
            c.close()
        browser.close()

    with open(os.path.join(OUT, "report.json"), "w", encoding="utf-8") as f:
        json.dump(report, f, ensure_ascii=False, indent=2)
    print(json.dumps(report, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
