# -*- coding: utf-8 -*-
"""xgui - minimal GUI for the x downloader. Paste a link, it downloads."""
import os
import json
import queue
import re
import shutil
import subprocess
import threading
import tkinter as tk
from tkinter import scrolledtext, ttk

XDL_DIR = os.path.dirname(os.path.abspath(__file__))
PS1 = os.path.join(XDL_DIR, "x.ps1")


def load_root():
    """Read root from config.json; fall back to Downloads\\X-Media."""
    cfg_path = os.path.join(XDL_DIR, "config.json")
    try:
        with open(cfg_path, encoding="utf-8-sig") as f:
            root = json.load(f).get("root", "")
        if root:
            return root
    except Exception:
        pass
    return os.path.join(os.path.expanduser("~"), "Downloads", "X-Media")


ROOT = load_root()

# ---- dark theme palette ----
BG        = "#1e1e1e"
PANEL     = "#252526"
ENTRY_BG  = "#3c3c3c"
BTN_BG    = "#333333"
BTN_ACTIVE= "#454545"
BAR_BG    = "#2d2d2d"
BAR_FG    = "#0e639c"
FG        = "#d4d4d4"
FG_MUTED  = "#969696"
OK_FG     = "#4ec9b0"
ERR_FG    = "#f48771"
BUSY_FG   = "#dcdcaa"

SITES = {
    "x": ("X / Twitter", os.path.join(ROOT, "X")),
    "instagram": ("Instagram", os.path.join(ROOT, "instagram")),
    "threads": ("Threads", os.path.join(ROOT, "threads")),
    "reddit": ("Reddit", os.path.join(ROOT, "reddit")),
    "youtube": ("YouTube", os.path.join(ROOT, "youtube")),
}
PATTERNS = [
    ("threads", re.compile(r"threads\.(?:com|net)", re.I)),
    ("instagram", re.compile(r"instagram\.com", re.I)),
    ("reddit", re.compile(r"reddit\.com|redd\.it", re.I)),
    ("youtube", re.compile(r"youtube\.com|youtu\.be|youtube-nocookie\.com", re.I)),
    ("x", re.compile(r"(?:^|//|\.)(?:x|twitter)\.com", re.I)),
]
CREATE_NO_WINDOW = 0x08000000
URL_RE = re.compile(r"https?://[^\s\"'<>]+")
PROGRESS_RE = re.compile(r"\[download\]\s+(\d+(?:\.\d+)?)%")


def detect(url):
    for key, pat in PATTERNS:
        if pat.search(url):
            return key
    return None


class App:
    def __init__(self, root):
        self.root = root
        self.ui_q = queue.Queue()
        self.tasks = queue.Queue()
        self.busy = False
        self.proc = None
        self.last_site = None
        self.suppress_summary = False
        self.before_files = {}
        self.last_files = []
        self.log_visible = True
        self.saved_geom = None

        root.title("x downloader")
        root.geometry("560x450")
        root.minsize(460, 340)
        root.configure(bg=BG)
        root.protocol("WM_DELETE_WINDOW", self.on_close)

        style = ttk.Style()
        style.configure(
            "Dark.Horizontal.TProgressbar",
            troughcolor=BAR_BG, background=BAR_FG,
            bordercolor=BAR_BG, lightcolor=BAR_FG, darkcolor=BAR_FG,
        )

        top = tk.Frame(root, bg=BG)
        top.pack(fill="x", padx=12, pady=(12, 6))

        self.lbl_hint = tk.Label(
            top, text="粘贴链接即自动下载  (X / Instagram / Threads / Reddit / YouTube)",
            font=("Microsoft YaHei UI", 10), bg=BG, fg=FG_MUTED,
        )
        self.lbl_hint.pack(anchor="w")

        self.entry = tk.Entry(
            top, font=("Consolas", 10), relief="solid", bd=1,
            bg=ENTRY_BG, fg=FG, insertbackground=FG,
            selectbackground=BAR_FG, selectforeground="#ffffff",
        )
        self.entry.pack(fill="x", pady=(6, 0), ipady=5)
        self.entry.focus_set()
        self.entry.bind("<Return>", self.on_enter)
        self.entry.bind("<Control-v>", self.on_paste)
        self.entry.bind("<<Paste>>", self.on_paste)

        self.lbl_status = tk.Label(
            top, text="就绪", font=("Microsoft YaHei UI", 9),
            bg=BG, fg=FG_MUTED, anchor="w",
        )
        self.lbl_status.pack(fill="x", pady=(6, 0))

        # ---- progress bar ----
        self.pbar = ttk.Progressbar(
            top, orient="horizontal", mode="determinate",
            maximum=100, value=0, style="Dark.Horizontal.TProgressbar",
        )
        self.pbar.pack(fill="x", pady=(5, 0))

        # ---- collapsible log panel ----
        # bottom bar is packed FIRST so it keeps its height; log expands around it
        self.log_frame = tk.Frame(root, bg=BG)
        self.log = scrolledtext.ScrolledText(
            self.log_frame, font=("Consolas", 9), relief="solid", bd=1,
            wrap="word", state="disabled", bg=PANEL, fg=FG,
            insertbackground=FG, selectbackground=BAR_FG,
            height=10,
        )
        self.log.pack(fill="both", expand=True)
        self.log.vbar.configure(
            bg=PANEL, troughcolor=PANEL, activebackground=BTN_ACTIVE,
        )

        bottom = tk.Frame(root, bg=BG)
        bottom.pack(side="bottom", fill="x", padx=12, pady=(0, 12))
        self.log_frame.pack(fill="both", expand=True, padx=12, pady=6)

        def mkbutton(parent, text, command, width):
            return tk.Button(
                parent, text=text, font=("Microsoft YaHei UI", 9),
                command=command, width=width, bg=BTN_BG, fg=FG,
                activebackground=BTN_ACTIVE, activeforeground=FG,
                relief="flat", overrelief="flat", bd=1,
            )

        self.btn_result = mkbutton(bottom, "打开文件", self.open_result, 9)
        self.btn_result.pack(side="left")

        self.btn_open = mkbutton(bottom, "文件夹", self.open_folder, 8)
        self.btn_open.pack(side="left", padx=(5, 0))

        self.btn_log = mkbutton(bottom, "收起日志 ▴", self.toggle_log, 11)
        self.btn_log.pack(side="left", padx=(5, 0))

        self.btn_clear = mkbutton(bottom, "清空", self.clear_log, 6)
        self.btn_clear.pack(side="left", padx=(5, 0))

        self.lbl_queue = tk.Label(
            bottom, text="", font=("Microsoft YaHei UI", 9),
            bg=BG, fg=FG_MUTED, anchor="e",
        )
        self.lbl_queue.pack(side="right", fill="x", expand=True)

        self.root.after(80, self.poll)
        self.append("粘贴链接后自动开始。支持多个链接一次粘贴。\n")

    # ---------- input ----------
    def on_paste(self, event=None):
        self.root.after(60, self.submit_entry)

    def on_enter(self, event=None):
        self.submit_entry()
        return "break"

    def submit_entry(self):
        text = self.entry.get().strip()
        if not text:
            return
        urls = URL_RE.findall(text)
        if not urls:
            self.append("[!] 没识别到链接\n")
            return
        self.entry.delete(0, "end")
        for u in urls:
            self.tasks.put(u.rstrip(".,;)"))
        self.append(f"[+] 收到 {len(urls)} 个链接\n")
        self.pump()

    # ---------- worker ----------
    def snapshot(self, folder):
        snap = {}
        try:
            for name in os.listdir(folder):
                p = os.path.join(folder, name)
                if os.path.isfile(p):
                    st = os.stat(p)
                    snap[name] = (st.st_size, st.st_mtime)
        except OSError:
            pass
        return snap

    def pump(self):
        if self.busy or self.tasks.empty():
            self.lbl_queue.configure(text=f"队列 {self.tasks.qsize()}" if not self.tasks.empty() else "")
            return
        url = self.tasks.get()
        self.busy = True
        self.suppress_summary = False
        site = detect(url)
        self.last_site = site
        label, folder = SITES.get(site, ("未知站点", ROOT))
        self.before_files = self.snapshot(folder)
        self.last_files = []
        self.root.title(f"x downloader - {label}")
        self.lbl_hint.configure(text=f"{label}  ->  {folder}")
        self.lbl_status.configure(text=f"下载中: {label}", fg=BUSY_FG)
        self.pbar.configure(mode="indeterminate", value=0)
        self.pbar.start(10)
        self.append(f"\n>>> [{label}] {url}\n")
        threading.Thread(target=self.run, args=(url,), daemon=True).start()

    def handle_line(self, text):
        """One stdout line from PowerShell; route progress lines to the bar."""
        m = PROGRESS_RE.search(text)
        if m:
            self.ui_q.put(("progress", float(m.group(1))))
            return
        if text.startswith("Done. Root:"):
            self.suppress_summary = True
        if self.suppress_summary:
            return
        self.ui_q.put(("log", text + "\n"))

    def run(self, url):
        ps = shutil.which("powershell") or shutil.which("powershell.exe")
        if not ps:
            ps = os.path.join(
                os.environ.get("WINDIR", r"C:\Windows"),
                "System32", "WindowsPowerShell", "v1.0", "powershell.exe",
            )
        cmd = [
            ps,
            "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", PS1, url,
        ]
        try:
            self.proc = subprocess.Popen(
                cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                bufsize=0, creationflags=CREATE_NO_WINDOW,
            )
            fd = self.proc.stdout.fileno()
            buf = b""
            while True:
                chunk = os.read(fd, 4096)
                if not chunk:
                    break
                buf += chunk
                # yt-dlp refreshes progress with \r, logs with \n; split on both
                while True:
                    positions = [i for i, c in enumerate(buf) if c in (10, 13)]
                    if not positions:
                        break
                    idx = positions[0]
                    raw = buf[:idx]
                    buf = buf[idx + 1:]
                    if raw:
                        self.handle_line(raw.decode("utf-8", errors="replace"))
            if buf:
                self.handle_line(buf.decode("utf-8", errors="replace"))
            code = self.proc.wait()
            self.ui_q.put(("done", code))
        except Exception as e:
            self.ui_q.put(("log", f"[!] {e}\n"))
            self.ui_q.put(("done", -1))

    # ---------- ui updates ----------
    def poll(self):
        try:
            while True:
                kind, payload = self.ui_q.get_nowait()
                if kind == "log":
                    self.append(payload)
                elif kind == "progress":
                    self.on_progress(payload)
                elif kind == "done":
                    self.busy = False
                    self.proc = None
                    label, folder = SITES.get(self.last_site, ("完成", ROOT))
                    ok = payload == 0
                    self.lbl_status.configure(
                        text=("完成: " if ok else "结束(有错误): ") + label,
                        fg=OK_FG if ok else ERR_FG,
                    )
                    self.finish_progress()
                    after = self.snapshot(folder)
                    fresh = [n for n in after if n not in self.before_files]
                    changed = [n for n in after
                               if n in self.before_files and after[n] != self.before_files[n]]
                    names = fresh + changed
                    names.sort(key=lambda n: after[n][1], reverse=True)
                    self.last_files = [os.path.join(folder, n) for n in names]
                    if self.last_files:
                        self.append(f"[{'OK' if ok else '!'}] {os.path.basename(self.last_files[0])}\n")
                    else:
                        self.append(f"[{'OK' if ok else '!'}] -> {folder}\n")
                    self.root.title("x downloader")
                    self.pump()
        except queue.Empty:
            pass
        self.root.after(80, self.poll)

    def on_progress(self, pct):
        if str(self.pbar["mode"]) != "determinate":
            self.pbar.stop()
            self.pbar.configure(mode="determinate", maximum=100)
        self.pbar["value"] = max(0, min(100, pct))

    def finish_progress(self):
        self.pbar.stop()
        self.pbar.configure(mode="determinate", value=100)

    def append(self, text):
        self.log.configure(state="normal")
        self.log.insert("end", text)
        self.log.see("end")
        self.log.configure(state="disabled")

    def clear_log(self):
        self.log.configure(state="normal")
        self.log.delete("1.0", "end")
        self.log.configure(state="disabled")

    def toggle_log(self):
        if self.log_visible:
            self.saved_geom = self.root.geometry()
            self.log_frame.pack_forget()
            self.btn_log.configure(text="展开日志 ▾")
            self.log_visible = False
            self.root.minsize(460, 170)
            m = re.match(r"(\d+)x(\d+)\+(-?\d+)\+(-?\d+)", self.saved_geom)
            if m:
                self.root.geometry(f"{m.group(1)}x175+{m.group(3)}+{m.group(4)}")
        else:
            self.log_frame.pack(fill="both", expand=True, padx=12, pady=6)
            self.log_frame.tkraise()
            self.btn_log.configure(text="收起日志 ▴")
            self.log_visible = True
            self.root.minsize(460, 340)
            if self.saved_geom:
                self.root.geometry(self.saved_geom)

    def open_result(self):
        """Open the last downloaded file with the system default app."""
        if self.last_files:
            path = self.last_files[0]
            if os.path.exists(path):
                os.startfile(path)
                return
        self.open_folder()

    def open_folder(self):
        label, folder = SITES.get(self.last_site, ("X / Twitter", ROOT))
        if os.path.isdir(folder):
            os.startfile(folder)
        else:
            os.startfile(ROOT)

    def on_close(self):
        if self.proc and self.proc.poll() is None:
            self.proc.terminate()
        self.root.destroy()


if __name__ == "__main__":
    App(tk.Tk()).root.mainloop()
