#!/usr/bin/env python3
"""macOS-Setup-Assistant-styled wizard for macos-kde.

This does not reimplement the install logic — it's a front end that
collects a couple of options, then runs install.sh in a real pseudo-terminal
(pty) embedded in this window instead of a separate terminal app. The sudo
password prompt and AUR PKGBUILD review still happen exactly as they do on
the command line — nothing here suppresses or auto-answers them, they just
appear in the log panel below instead of a popped-up window.
"""
import os
import pty
import re
import shlex
import select
import sys
import time
from pathlib import Path

from PySide6.QtCore import QPointF, QRectF, Qt, QThread, QTimer, Signal
from PySide6.QtGui import (
    QColor,
    QLinearGradient,
    QPainter,
    QPainterPath,
    QPen,
    QPixmap,
    QTextCursor,
)
from PySide6.QtWidgets import (
    QApplication,
    QGraphicsDropShadowEffect,
    QHBoxLayout,
    QLabel,
    QLineEdit,
    QPlainTextEdit,
    QPushButton,
    QProgressBar,
    QSlider,
    QStackedWidget,
    QStyle,
    QVBoxLayout,
    QWidget,
)

REPO_DIR = Path(__file__).resolve().parent.parent
INSTALL_SCRIPT = REPO_DIR / "install.sh"

# Hold the "Installing" page open for at least this long even if the real
# work finishes faster (e.g. an idempotent re-run where everything's already
# installed) — otherwise it can flash by too fast to read.
MIN_INSTALL_DISPLAY_SECONDS = 30

ACCENT = "#0071e3"
TEXT_PRIMARY = "#1d1d1f"
TEXT_SECONDARY = "#6e6e73"
BORDER = "#d2d2d7"
BG_TOP = "#f6f6f8"
BG_BOTTOM = "#e7e7ea"
SUCCESS_TOP = "#c9f2c9"
SUCCESS_BOTTOM = "#1f9c4d"
SUCCESS_WAVE = "#157a3a"
FAILURE_TOP = "#f7d3d0"
FAILURE_BOTTOM = "#c0392b"
FAILURE_WAVE = "#922b21"

# Prefer real San Francisco if it ever happens to be installed, then the
# closest common Linux stand-ins, before falling back to a generic sans.
FONT_STACK = (
    '.AppleSystemUIFont, "SF Pro Text", "SF Pro Display", "Inter", '
    '"Helvetica Neue", "Segoe UI", "Noto Sans", sans-serif'
)
MONO_STACK = '"SF Mono", Menlo, Consolas, "DejaVu Sans Mono", monospace'

STYLESHEET = f"""
QWidget {{
    color: {TEXT_PRIMARY};
    font-family: {FONT_STACK};
}}
QWidget#page {{
    background: qlineargradient(x1:0, y1:0, x2:0, y2:1,
        stop:0 {BG_TOP}, stop:1 {BG_BOTTOM});
}}
QWidget#navArea {{
    background: {BG_BOTTOM};
}}
QLabel#title {{
    font-weight: 600;
}}
QLabel#subtitle {{
    font-size: 13px;
    color: {TEXT_SECONDARY};
}}
QLabel#body {{
    font-size: 12.5px;
    color: {TEXT_PRIMARY};
}}
QPushButton#primary {{
    background: {ACCENT};
    color: white;
    border: none;
    border-radius: 18px;
    padding: 8px 30px;
    min-height: 20px;
    font-size: 13px;
    font-weight: 600;
}}
QPushButton#primary:disabled {{
    background: #a9d1fb;
}}
QPushButton#primary:hover {{
    background: #0077ed;
}}
QPushButton#primary:pressed {{
    background: #005fc4;
}}
QPushButton#secondary {{
    background: transparent;
    color: {TEXT_SECONDARY};
    border: none;
    font-size: 12.5px;
}}
QPushButton#secondary:hover {{
    color: {ACCENT};
}}
QPushButton#secondary:disabled {{
    color: transparent;
}}
QProgressBar {{
    border: none;
    border-radius: 3px;
    background: #dcdce0;
    height: 6px;
    text-align: center;
}}
QProgressBar::chunk {{
    background: {ACCENT};
    border-radius: 3px;
}}
QSlider::groove:horizontal {{
    height: 4px;
    background: {BORDER};
    border-radius: 2px;
}}
QSlider::sub-page:horizontal {{
    height: 4px;
    background: {ACCENT};
    border-radius: 2px;
}}
QSlider::handle:horizontal {{
    background: #ffffff;
    border: 1px solid #c7c7cc;
    width: 16px;
    height: 16px;
    margin: -6px 0;
    border-radius: 8px;
}}
QSlider::handle:horizontal:hover {{
    border-color: {ACCENT};
}}
QPlainTextEdit#log {{
    background: #ffffff;
    border: 1px solid {BORDER};
    border-radius: 8px;
    padding: 8px;
    font-family: {MONO_STACK};
    font-size: 11px;
    color: {TEXT_PRIMARY};
}}
QLineEdit#terminalInput {{
    background: #ffffff;
    border: 1px solid {BORDER};
    border-radius: 6px;
    padding: 7px 10px;
    font-family: {MONO_STACK};
    font-size: 12px;
}}
QLineEdit#terminalInput:focus {{
    border: 1px solid {ACCENT};
}}
"""


# ============================================================================
# Embedded terminal — runs install.sh in a real pseudo-terminal so sudo and
# makepkg still see an interactive tty (password prompts, AUR review), but
# the output/input happens inside this window instead of a separate one.
# ============================================================================

_ANSI_RE = re.compile(r"\x1b\[[0-9;?]*[a-zA-Z]|\x1b\].*?(?:\x07|\x1b\\)|\x1b[=>]")
_CR_OVERWRITE_RE = re.compile(r"[^\n]*\r")
_STEP_RE = re.compile(r"==>\s*\[(\d+)/(\d+)\]")


class PtyRunner(QThread):
    output_received = Signal(str)
    finished_signal = Signal(int)

    def __init__(self, command, parent=None):
        super().__init__(parent)
        self._command = command
        self._master_fd = None

    def run(self):
        pid, master_fd = pty.fork()
        if pid == 0:
            # Child: replace this process image with the real install run.
            os.execvp("bash", ["bash", "-c", self._command])
            os._exit(127)  # only reached if execvp itself fails

        self._master_fd = master_fd
        while True:
            try:
                ready, _, _ = select.select([master_fd], [], [], 0.2)
            except (OSError, ValueError):
                break
            if master_fd not in ready:
                continue
            try:
                data = os.read(master_fd, 4096)
            except OSError:
                break
            if not data:
                break
            text = data.decode("utf-8", errors="replace")
            text = _ANSI_RE.sub("", text)
            text = text.replace("\r\n", "\n")
            text = _CR_OVERWRITE_RE.sub("", text)  # collapse \r-style line overwrites
            if text:
                self.output_received.emit(text)

        exit_code = 1
        try:
            _, status = os.waitpid(pid, 0)
            if os.WIFEXITED(status):
                exit_code = os.WEXITSTATUS(status)
        except ChildProcessError:
            pass
        self.finished_signal.emit(exit_code)

    def write_input(self, text):
        if self._master_fd is not None:
            try:
                os.write(self._master_fd, (text + "\n").encode())
            except OSError:
                pass


def render_badge(diameter=190, top_color="#f6e7c9", bottom_color="#1f5fd1",
                  wave_color="#0d3fa0", ring=7):
    """An original abstract wave-gradient circle, in the spirit of the
    macOS installer's badge art without reproducing Apple's actual artwork."""
    pixmap = QPixmap(diameter, diameter)
    pixmap.fill(Qt.transparent)
    painter = QPainter(pixmap)
    painter.setRenderHint(QPainter.Antialiasing)

    painter.setPen(Qt.NoPen)
    painter.setBrush(QColor("white"))
    painter.drawEllipse(0, 0, diameter, diameter)

    inner = diameter - 2 * ring
    inner_rect = QRectF(ring, ring, inner, inner)
    clip = QPainterPath()
    clip.addEllipse(inner_rect)
    painter.setClipPath(clip)

    gradient = QLinearGradient(inner_rect.topLeft(), inner_rect.bottomRight())
    gradient.setColorAt(0.0, QColor(top_color))
    gradient.setColorAt(1.0, QColor(bottom_color))
    painter.fillRect(inner_rect, gradient)

    x0, y0 = inner_rect.left(), inner_rect.top()
    wave = QPainterPath()
    wave.moveTo(x0, y0 + inner * 0.62)
    wave.cubicTo(
        x0 + inner * 0.25, y0 + inner * 0.48,
        x0 + inner * 0.42, y0 + inner * 0.78,
        x0 + inner * 0.64, y0 + inner * 0.58,
    )
    wave.cubicTo(
        x0 + inner * 0.82, y0 + inner * 0.42,
        x0 + inner * 0.92, y0 + inner * 0.68,
        x0 + inner, y0 + inner * 0.5,
    )
    wave.lineTo(x0 + inner, y0 + inner)
    wave.lineTo(x0, y0 + inner)
    wave.closeSubpath()
    painter.setOpacity(0.85)
    painter.setBrush(QColor(wave_color))
    painter.drawPath(wave)
    painter.setOpacity(1.0)

    pen = QPen(QColor(255, 255, 255, 100))
    pen.setWidthF(max(1.5, diameter * 0.008))
    painter.setPen(pen)
    painter.drawLine(
        QPointF(x0, y0 + inner * 0.32),
        QPointF(x0 + inner, y0 + inner * 0.7),
    )

    painter.end()
    return pixmap


def make_badge_label(diameter=190, **colors):
    label = QLabel()
    label.setPixmap(render_badge(diameter, **colors))
    label.setFixedSize(diameter, diameter)
    shadow = QGraphicsDropShadowEffect()
    shadow.setBlurRadius(36)
    shadow.setOffset(0, 14)
    shadow.setColor(QColor(0, 0, 0, 70))
    label.setGraphicsEffect(shadow)
    return label


def centered(widget):
    row = QHBoxLayout()
    row.addStretch(1)
    row.addWidget(widget)
    row.addStretch(1)
    return row


def make_title(text, size=26):
    label = QLabel(text)
    label.setObjectName("title")
    label.setAlignment(Qt.AlignCenter)
    label.setWordWrap(True)
    label.setStyleSheet(f"font-size: {size}px;")
    return label


def make_subtitle(text):
    label = QLabel(text)
    label.setObjectName("subtitle")
    label.setAlignment(Qt.AlignCenter)
    label.setWordWrap(True)
    return label


class Page(QWidget):
    def __init__(self):
        super().__init__()
        self.setObjectName("page")
        self.setAttribute(Qt.WA_StyledBackground, True)
        self.layout_ = QVBoxLayout(self)
        self.layout_.setContentsMargins(48, 32, 48, 32)
        self.layout_.setSpacing(8)


class WelcomePage(Page):
    def __init__(self):
        super().__init__()
        self.layout_.addStretch(2)
        self.layout_.addLayout(centered(make_badge_label(190)))
        self.layout_.addSpacing(22)
        self.layout_.addWidget(make_title("macos-kde", 30))
        self.layout_.addWidget(make_subtitle(
            "To set up the macOS-Tahoe-style look, click Continue."))
        self.layout_.addStretch(3)


class OptionsPage(Page):
    def __init__(self):
        super().__init__()
        self.refraction_value = 12
        self.opacity_value = 85

        self.layout_.addStretch(1)
        self.layout_.addWidget(make_title("Customize the Glass Effect", 22))
        self.layout_.addWidget(make_subtitle(
            "You can change these later by re-running the installer."))
        self.layout_.addSpacing(24)
        self.layout_.addWidget(self._make_slider_row(
            "Refraction strength", 0, 20, self.refraction_value,
            self._on_refraction_changed))
        self.layout_.addWidget(self._make_slider_row(
            "Dock opacity", 0, 100, self.opacity_value,
            self._on_opacity_changed))
        self.layout_.addStretch(2)

    def _make_slider_row(self, label_text, minimum, maximum, default, on_change):
        row = QWidget()
        row_layout = QVBoxLayout(row)
        row_layout.setContentsMargins(0, 8, 0, 0)

        header = QHBoxLayout()
        label = QLabel(label_text)
        label.setObjectName("body")
        value_label = QLabel(str(default))
        value_label.setObjectName("subtitle")
        header.addWidget(label)
        header.addStretch(1)
        header.addWidget(value_label)
        row_layout.addLayout(header)

        slider = QSlider(Qt.Horizontal)
        slider.setMinimum(minimum)
        slider.setMaximum(maximum)
        slider.setValue(default)
        slider.valueChanged.connect(lambda v: value_label.setText(str(v)))
        slider.valueChanged.connect(on_change)
        row_layout.addWidget(slider)
        return row

    def _on_refraction_changed(self, value):
        self.refraction_value = value

    def _on_opacity_changed(self, value):
        self.opacity_value = value


class ReadyPage(Page):
    def __init__(self):
        super().__init__()
        self.layout_.addStretch(1)
        self.layout_.addWidget(make_title("Ready to Install", 24))
        self.layout_.addWidget(make_subtitle(
            "This will set up the following on your KDE Plasma desktop:"))
        self.layout_.addSpacing(14)

        body = QLabel(
            "•  The MacTahoe global theme and icon theme\n"
            "•  Kvantum, for consistent Qt app theming\n"
            "•  A clear “Liquid Glass” refraction effect on your top bar and dock\n"
            "•  Better Blur, for GTK app window blur (optional, best-effort)"
        )
        body.setObjectName("body")
        body.setAlignment(Qt.AlignLeft)
        body.setWordWrap(True)
        body.setFixedWidth(360)
        self.layout_.addLayout(centered(body))
        self.layout_.addSpacing(14)

        self.layout_.addWidget(make_subtitle(
            "Progress, your password prompt, and AUR review all happen right "
            "here on the next screen — nothing opens in a separate window."))
        self.layout_.addStretch(2)


class InstallingPage(Page):
    def __init__(self):
        super().__init__()
        self.layout_.setContentsMargins(40, 26, 40, 20)
        self.layout_.setSpacing(6)

        self.layout_.addWidget(make_title("Installing macos-kde", 20))
        self.subtitle_label = make_subtitle("Starting…")
        self.layout_.addWidget(self.subtitle_label)
        self.layout_.addSpacing(8)

        self.progress = QProgressBar()
        self.progress.setRange(0, 0)  # indeterminate until the first step marker arrives
        self.layout_.addWidget(self.progress)
        self.layout_.addSpacing(10)

        self.log_view = QPlainTextEdit()
        self.log_view.setObjectName("log")
        self.log_view.setReadOnly(True)
        self.log_view.setMaximumBlockCount(4000)
        self.layout_.addWidget(self.log_view, 1)

        self.input_field = QLineEdit()
        self.input_field.setObjectName("terminalInput")
        self.input_field.setPlaceholderText(
            "Type here and press Enter — e.g. your sudo password, or y/n for AUR prompts")
        self.layout_.addWidget(self.input_field)

    def append_output(self, text):
        cursor = self.log_view.textCursor()
        cursor.movePosition(QTextCursor.MoveOperation.End)
        cursor.insertText(text)
        self.log_view.setTextCursor(cursor)
        self.log_view.ensureCursorVisible()


class SummaryPage(Page):
    def __init__(self):
        super().__init__()
        self.layout_.addStretch(2)
        self.badge_label = make_badge_label(
            150, top_color=SUCCESS_TOP, bottom_color=SUCCESS_BOTTOM, wave_color=SUCCESS_WAVE)
        self.layout_.addLayout(centered(self.badge_label))
        self.layout_.addSpacing(18)
        self.title_label = make_title("The installation was completed successfully.", 20)
        self.layout_.addWidget(self.title_label)
        self.subtitle_label = make_subtitle("The software was installed.")
        self.layout_.addWidget(self.subtitle_label)
        self.layout_.addSpacing(14)

        self.body = QLabel(
            "To finish:\n\n"
            "1.  System Settings → Colors & Themes → Global Theme → MacTahoe-dark\n"
            "2.  Log out and back in (or restart KWin) so the Glass effect "
            "takes over the panel"
        )
        self.body.setObjectName("body")
        self.body.setAlignment(Qt.AlignLeft)
        self.body.setWordWrap(True)
        self.body.setFixedWidth(360)
        self.layout_.addLayout(centered(self.body))
        self.layout_.addStretch(3)

    def set_result(self, success: bool):
        if success:
            self.badge_label.setPixmap(render_badge(
                150, top_color=SUCCESS_TOP, bottom_color=SUCCESS_BOTTOM, wave_color=SUCCESS_WAVE))
            self.title_label.setText("The installation was completed successfully.")
            self.subtitle_label.setText("The software was installed.")
            self.body.setText(
                "To finish:\n\n"
                "1.  System Settings → Colors & Themes → Global Theme → MacTahoe-dark\n"
                "2.  Log out and back in (or restart KWin) so the Glass effect "
                "takes over the panel"
            )
        else:
            self.badge_label.setPixmap(render_badge(
                150, top_color=FAILURE_TOP, bottom_color=FAILURE_BOTTOM, wave_color=FAILURE_WAVE))
            self.title_label.setText("The installation did not finish successfully.")
            self.subtitle_label.setText("Something went wrong.")
            self.body.setText(
                "Go back to see the full log from the install step — the error "
                "should be near the end of it. Non-fatal package failures (like "
                "Better Blur) are reported inline there but don't stop the rest "
                "of the install; this means something else failed."
            )


class Wizard(QWidget):
    NORMAL_SIZE = (580, 520)
    INSTALLING_SIZE = (620, 640)

    def __init__(self):
        super().__init__()
        self.setWindowTitle("Install macos-kde")
        self.setFixedSize(*self.NORMAL_SIZE)

        self.pages = [
            WelcomePage(),
            OptionsPage(),
            ReadyPage(),
            InstallingPage(),
            SummaryPage(),
        ]
        self.options_page = self.pages[1]
        self.installing_page = self.pages[3]
        self.summary_page = self.pages[4]

        self.stack = QStackedWidget()
        for page in self.pages:
            self.stack.addWidget(page)

        self.next_button = QPushButton("Continue")
        self.next_button.setObjectName("primary")
        self.next_button.setCursor(Qt.PointingHandCursor)
        self.next_button.clicked.connect(self.go_next)
        next_shadow = QGraphicsDropShadowEffect()
        next_shadow.setBlurRadius(24)
        next_shadow.setOffset(0, 8)
        next_shadow.setColor(QColor(0, 90, 200, 90))
        self.next_button.setGraphicsEffect(next_shadow)

        self.back_button = QPushButton("Go Back")
        self.back_button.setObjectName("secondary")
        self.back_button.setCursor(Qt.PointingHandCursor)
        self.back_button.clicked.connect(self.go_back)

        nav_area = QWidget()
        nav_area.setObjectName("navArea")
        nav_area.setAttribute(Qt.WA_StyledBackground, True)
        nav_layout = QVBoxLayout(nav_area)
        nav_layout.setContentsMargins(24, 20, 24, 24)
        nav_layout.setSpacing(10)
        nav_layout.addLayout(centered(self.next_button))
        nav_layout.addLayout(centered(self.back_button))

        outer = QVBoxLayout(self)
        outer.setContentsMargins(0, 0, 0, 0)
        outer.setSpacing(0)
        outer.addWidget(self.stack, 1)
        outer.addWidget(nav_area)

        self.installing_page.input_field.returnPressed.connect(self._on_input_submitted)

        self.runner = None
        self._install_start_time = None
        self._install_success = False
        self._total_steps = None
        self._tail = ""
        self._sync_buttons()

    def current_index(self):
        return self.stack.currentIndex()

    def go_back(self):
        self.stack.setCurrentIndex(self.current_index() - 1)
        self._sync_buttons()

    def go_next(self):
        index = self.current_index()
        if index == 2:  # Ready page: "Install" kicks off the real work
            self.start_install()
            return
        if index == len(self.pages) - 1:  # Summary: "Close"
            self.close()
            return
        self.stack.setCurrentIndex(index + 1)
        self._sync_buttons()

    def _sync_buttons(self):
        index = self.current_index()
        on_summary_failure = index == 4 and not self._install_success
        self.back_button.setEnabled(index not in (0, 3, 4) or on_summary_failure)
        self.back_button.setVisible(index != 4 or on_summary_failure)
        if index == 2:
            self.next_button.setText("Install")
            self.next_button.setEnabled(True)
        elif index == 3:
            self.next_button.setText("Installing…")
            self.next_button.setEnabled(False)
        elif index == 4:
            self.next_button.setText("Close")
            self.next_button.setEnabled(True)
        else:
            self.next_button.setText("Continue")
            self.next_button.setEnabled(True)

    def start_install(self):
        self.setFixedSize(*self.INSTALLING_SIZE)
        self.stack.setCurrentIndex(3)
        self._sync_buttons()

        self.installing_page.log_view.clear()
        self.installing_page.subtitle_label.setText("Starting…")
        self.installing_page.progress.setRange(0, 0)
        self._total_steps = None
        self._tail = ""
        self._install_start_time = time.monotonic()

        refraction = self.options_page.refraction_value
        opacity = self.options_page.opacity_value
        inner_cmd = (
            f"cd {shlex.quote(str(REPO_DIR))} && "
            f"LIQUID_GLASS_REFRACTION_STRENGTH={refraction} "
            f"LIQUID_GLASS_DOCK_OPACITY={opacity} ./install.sh"
        )

        self.runner = PtyRunner(inner_cmd, self)
        self.runner.output_received.connect(self._on_output)
        self.runner.finished_signal.connect(self._on_process_finished)
        self.runner.start()

    def _on_input_submitted(self):
        text = self.installing_page.input_field.text()
        self.installing_page.input_field.clear()
        if self.runner is not None:
            self.runner.write_input(text)

    def _on_output(self, text):
        self.installing_page.append_output(text)

        # Track whether the trailing (possibly incomplete) line looks like a
        # password prompt, to mask what the user types for it — purely a
        # local-echo nicety; the pty itself already suppresses the real
        # terminal echo while sudo is reading the password.
        self._tail = (self._tail + text)[-200:]
        last_line = self._tail.rsplit("\n", 1)[-1]
        if "password" in last_line.lower():
            self.installing_page.input_field.setEchoMode(QLineEdit.Password)
        else:
            self.installing_page.input_field.setEchoMode(QLineEdit.Normal)

        for match in _STEP_RE.finditer(text):
            current, total = int(match.group(1)), int(match.group(2))
            if self._total_steps is None:
                self._total_steps = total
                self.installing_page.progress.setRange(0, total)
            self.installing_page.progress.setValue(current)
            self.installing_page.subtitle_label.setText(f"Step {current} of {total}…")

    def _on_process_finished(self, exit_code):
        self._install_success = exit_code == 0
        if self._install_success and self._total_steps:
            self.installing_page.progress.setValue(self._total_steps)
        self.installing_page.subtitle_label.setText(
            "Done." if self._install_success else f"Exited with an error (code {exit_code}).")

        elapsed = time.monotonic() - (self._install_start_time or time.monotonic())
        remaining_ms = max(0.0, MIN_INSTALL_DISPLAY_SECONDS - elapsed) * 1000
        QTimer.singleShot(int(remaining_ms), self._show_summary)

    def _show_summary(self):
        self.setFixedSize(*self.NORMAL_SIZE)
        self.summary_page.set_result(self._install_success)
        self.stack.setCurrentIndex(4)
        self._sync_buttons()


def main():
    if not INSTALL_SCRIPT.exists():
        print(f"error: {INSTALL_SCRIPT} not found", file=sys.stderr)
        sys.exit(1)

    app = QApplication(sys.argv)
    app.setStyleSheet(STYLESHEET)

    window = Wizard()
    window.setWindowIcon(app.style().standardIcon(QStyle.SP_ComputerIcon))
    window.show()
    sys.exit(app.exec())


if __name__ == "__main__":
    main()
