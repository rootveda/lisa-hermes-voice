#!/usr/bin/env python3
"""Capture Hermes Workspace UI screenshots for docs (requires stack running on :13000).

Output numbering (sequential, no gaps):
  00 login-password
  01 main-after-login
  02 model-selector
  03 sidebar-navigation
  04 new-chat-before-message
  05 lisa-needs-first-message
  06 new-session-after-message
  07 lisa-active-listening
  08 lisa-inactive-ready
"""
from __future__ import annotations

import os
import sys
import time
from pathlib import Path

import httpx
from selenium import webdriver
from selenium.webdriver.chrome.options import Options
from selenium.webdriver.common.by import By
from selenium.webdriver.common.keys import Keys
from selenium.webdriver.support import expected_conditions as EC
from selenium.webdriver.support.ui import WebDriverWait

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "docs" / "screenshots"
WORKSPACE = os.environ.get("LISA_WORKSPACE_URL", "http://127.0.0.1:13000").rstrip("/")
WS_ENV = Path(os.environ.get("HERMES_WORKSPACE_DIR", Path.home() / "hermes-workspace")) / ".env"

# Legacy names removed by this script (duplicate or old numbering).
_STALE_FILES = (
    "03-main-chat.png",
    "04-model-selector.png",
    "05-new-chat-before-message.png",
    "06-lisa-needs-first-message.png",
    "07-new-session-after-message.png",
    "08-lisa-active-listening.png",
    "09-lisa-inactive-ready.png",
    "10-sidebar-navigation.png",
    "01-login-or-main.png",
)


def _password() -> str:
    raw = os.environ.get("HERMES_PASSWORD", "").strip()
    if raw:
        return raw
    if WS_ENV.is_file():
        for line in WS_ENV.read_text(encoding="utf-8").splitlines():
            if line.startswith("HERMES_PASSWORD="):
                return line.split("=", 1)[1].strip().strip('"').strip("'")
    sys.exit("HERMES_PASSWORD not set and workspace .env missing")


def _driver() -> webdriver.Chrome:
    opts = Options()
    opts.add_argument("--headless=new")
    opts.add_argument("--window-size=1440,900")
    opts.add_argument("--disable-gpu")
    opts.add_argument("--no-sandbox")
    opts.add_argument("--disable-dev-shm-usage")
    opts.add_argument("--use-fake-ui-for-media-stream")
    opts.add_argument("--use-fake-device-for-media-stream")
    return webdriver.Chrome(options=opts)


def _dismiss_splash(drv: webdriver.Chrome) -> None:
    drv.execute_script(
        "if (window.__dismissSplash) window.__dismissSplash();"
        "const s=document.getElementById('splash-screen');"
        "if(s){s.style.display='none';s.remove();}"
    )
    time.sleep(0.5)


def _shot(drv: webdriver.Chrome, name: str) -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    path = OUT / name
    drv.save_screenshot(str(path))
    print(f"  saved {path.relative_to(ROOT)}")


def _collapse_sidebar(drv: webdriver.Chrome) -> None:
    close_sb = drv.find_elements(
        By.XPATH,
        "//button[contains(@aria-label, 'Close Sidebar') or contains(., 'Close Sidebar')]",
    )
    if close_sb:
        close_sb[0].click()
        time.sleep(0.4)


def _open_sidebar(drv: webdriver.Chrome) -> None:
    open_sb = drv.find_elements(
        By.XPATH,
        "//button[contains(@aria-label, 'Open Sidebar') or contains(., 'Open Sidebar')]",
    )
    if open_sb:
        open_sb[0].click()
        time.sleep(0.5)


def _close_overlays(drv: webdriver.Chrome) -> None:
    drv.find_element(By.TAG_NAME, "body").send_keys(Keys.ESCAPE)
    time.sleep(0.3)


def _wait_login_form(drv: webdriver.Chrome, wait: WebDriverWait) -> None:
    _dismiss_splash(drv)
    wait.until(
        EC.visibility_of_element_located(
            (By.CSS_SELECTOR, "input[type='password'], input[placeholder='Password']")
        )
    )
    time.sleep(0.4)


def _login_via_ui(drv: webdriver.Chrome, wait: WebDriverWait, password: str) -> None:
    field = wait.until(
        EC.element_to_be_clickable(
            (By.CSS_SELECTOR, "input[type='password'], input[placeholder='Password']")
        )
    )
    field.clear()
    field.send_keys(password)
    btn = wait.until(EC.element_to_be_clickable((By.XPATH, "//button[contains(., 'Continue')]")))
    btn.click()
    wait.until(EC.presence_of_element_located((By.CSS_SELECTOR, "textarea[placeholder*='Ask anything']")))
    _dismiss_splash(drv)
    time.sleep(1)


def _go_main(drv: webdriver.Chrome, wait: WebDriverWait) -> None:
    drv.get(f"{WORKSPACE}/chat/main")
    wait.until(EC.presence_of_element_located((By.CSS_SELECTOR, "textarea[placeholder*='Ask anything']")))
    _dismiss_splash(drv)
    time.sleep(0.8)


def main() -> None:
    password = _password()
    drv = _driver()
    wait = WebDriverWait(drv, 30)
    try:
        for stale in _STALE_FILES:
            p = OUT / stale
            if p.is_file():
                p.unlink()

        drv.get(f"{WORKSPACE}/chat/main")
        _wait_login_form(drv, wait)
        _shot(drv, "00-login-password.png")

        _login_via_ui(drv, wait, password)
        _collapse_sidebar(drv)
        _shot(drv, "01-main-after-login.png")

        _go_main(drv, wait)
        _collapse_sidebar(drv)
        model_btn = drv.find_elements(
            By.XPATH,
            "//button[contains(@aria-label, 'Chat controls') or contains(@aria-label, 'current model')]",
        )
        if model_btn:
            model_btn[0].click()
            time.sleep(0.5)
        _shot(drv, "02-model-selector.png")
        _close_overlays(drv)

        _go_main(drv, wait)
        _open_sidebar(drv)
        _shot(drv, "03-sidebar-navigation.png")
        _collapse_sidebar(drv)

        drv.get(f"{WORKSPACE}/chat/new")
        wait.until(EC.presence_of_element_located((By.CSS_SELECTOR, "textarea[placeholder*='Ask anything']")))
        _dismiss_splash(drv)
        time.sleep(0.8)
        _shot(drv, "04-new-chat-before-message.png")

        lisa = drv.find_elements(By.XPATH, "//button[contains(., 'Lisa')]")
        if lisa:
            lisa[0].click()
            time.sleep(1)
        _shot(drv, "05-lisa-needs-first-message.png")

        box = wait.until(
            EC.element_to_be_clickable((By.CSS_SELECTOR, "textarea[placeholder*='Ask anything']"))
        )
        box.click()
        box.clear()
        box.send_keys("Hello")
        box.send_keys(Keys.ENTER)
        time.sleep(6)
        _dismiss_splash(drv)
        _collapse_sidebar(drv)
        _shot(drv, "06-new-session-after-message.png")

        lisa = drv.find_elements(By.XPATH, "//button[contains(., 'Lisa') or contains(., 'Start Lisa')]")
        if lisa:
            lisa[0].click()
            time.sleep(2)
        _shot(drv, "07-lisa-active-listening.png")

        stop = drv.find_elements(By.XPATH, "//button[contains(., 'Stop Lisa')]")
        if stop:
            stop[0].click()
            time.sleep(0.5)
        _shot(drv, "08-lisa-inactive-ready.png")
    finally:
        drv.quit()

    banner_src = ROOT / "scripts" / "lib" / "banner.sh"
    if banner_src.is_file():
        import subprocess

        out = subprocess.run(
            ["bash", "-c", f"source '{banner_src}' && print_hermes_voice_banner"],
            capture_output=True,
            text=True,
        )
        (OUT / "installer-banner.txt").write_text(out.stdout, encoding="utf-8")
        print("  saved docs/screenshots/installer-banner.txt")

    print("Done.")


if __name__ == "__main__":
    main()
