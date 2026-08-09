#!/usr/bin/env python3
"""macOS-Setup-Assistant-styled wizard for macos-kde.

This does not reimplement the install logic — it's a front end that
collects a couple of options, then hands off to install.sh in a real
terminal window. The sudo password prompt and AUR PKGBUILD review stay
exactly as interactive as they are on the command line; nothing here
suppresses or auto-answers them.
"""
import shlex
import shutil
import sys
from pathlib import Path

from PySide6.QtCore import QPointF, QProcess, QRectF, Qt
from PySide6.QtGui import QColor, QLinearGradient, QPainter, QPainterPath, QPen, QPixmap
from PySide6.QtWidgets import (
    QApplication,
    QGraphicsDropShadowEffect,
    QHBoxLayout,
    QLabel,
    QMessageBox,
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

ACCENT = "#0071e3"
TEXT_PRIMARY = "#1d1d1f"
TEXT_SECONDARY = "#6e6e73"
BORDER = "#d2d2d7"
BG_TOP = "#f6f6f8"
BG_BOTTOM = "#e7e7ea"

# Prefer real San Francisco if it ever happens to be installed, then the
# closest common Linux stand-ins, before falling back to a generic sans.
FONT_STACK = (
    '.AppleSystemUIFont, "SF Pro Text", "SF Pro Display", "Inter", '
    '"Helvetica Neue", "Segoe UI", "Noto Sans", sans-serif'
)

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
"""

# Tried in order; whichever is first found on PATH is used to run install.sh
# so its interactive prompts (sudo, makepkg diffs) still work normally.
TERMINALS = [
    ("konsole", lambda cmd: ["konsole", "-e", "bash", "-c", cmd]),
    ("kitty", lambda cmd: ["kitty", "bash", "-c", cmd]),
    ("xterm", lambda cmd: ["xterm", "-e", "bash", "-c", cmd]),
    ("gnome-terminal", lambda cmd: ["gnome-terminal", "--", "bash", "-c", cmd]),
    ("alacritty", lambda cmd: ["alacritty", "-e", "bash", "-c", cmd]),
    ("foot", lambda cmd: ["foot", "bash", "-c", cmd]),
    ("xfce4-terminal", lambda cmd: ["xfce4-terminal", "-x", "bash", "-c", cmd]),
    ("terminator", lambda cmd: ["terminator", "-x", "bash", "-c", cmd]),
    ("tilix", lambda cmd: ["tilix", "-e", f"bash -c {shlex.quote(cmd)}"]),
]


def find_terminal():
    for name, build_args in TERMINALS:
        if shutil.which(name):
            return name, build_args
    return None, None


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
            "A terminal window will open. You'll be asked for your password "
            "once, and to review AUR package builds — those prompts stay in "
            "your control."))
        self.layout_.addStretch(2)


class InstallingPage(Page):
    def __init__(self):
        super().__init__()
        self.layout_.addStretch(2)
        self.layout_.addWidget(make_title("Installing macos-kde", 22))
        self.layout_.addWidget(make_subtitle(
            "Check the terminal window for prompts and progress."))
        self.layout_.addSpacing(22)

        self.progress = QProgressBar()
        self.progress.setRange(0, 0)  # indeterminate — real progress isn't tracked
        self.progress.setFixedWidth(300)
        self.layout_.addLayout(centered(self.progress))
        self.layout_.addStretch(3)


class SummaryPage(Page):
    def __init__(self):
        super().__init__()
        self.layout_.addStretch(2)
        self.layout_.addLayout(centered(make_badge_label(
            150, top_color="#c9f2c9", bottom_color="#1f9c4d",
            wave_color="#157a3a")))
        self.layout_.addSpacing(18)
        self.layout_.addWidget(make_title(
            "The installation was completed successfully.", 20))
        self.layout_.addWidget(make_subtitle("The software was installed."))
        self.layout_.addSpacing(14)

        body = QLabel(
            "To finish:\n\n"
            "1.  System Settings → Colors & Themes → Global Theme → MacTahoe-dark\n"
            "2.  Log out and back in (or restart KWin) so the Glass effect "
            "takes over the panel"
        )
        body.setObjectName("body")
        body.setAlignment(Qt.AlignLeft)
        body.setWordWrap(True)
        body.setFixedWidth(360)
        self.layout_.addLayout(centered(body))
        self.layout_.addStretch(3)


class Wizard(QWidget):
    def __init__(self):
        super().__init__()
        self.setWindowTitle("Install macos-kde")
        self.setFixedSize(580, 520)

        self.pages = [
            WelcomePage(),
            OptionsPage(),
            ReadyPage(),
            InstallingPage(),
            SummaryPage(),
        ]
        self.options_page = self.pages[1]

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

        self.process = None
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
        self.back_button.setEnabled(index not in (0, 3, 4))
        self.back_button.setVisible(index != 4)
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
        terminal_name, build_args = find_terminal()
        if not terminal_name:
            QMessageBox.warning(
                self,
                "No Terminal Found",
                "Couldn't find a terminal emulator (tried konsole, kitty, "
                "xterm, gnome-terminal, alacritty, foot, xfce4-terminal, "
                "terminator, tilix).\n\n"
                "Install one, or run ./install.sh yourself in a terminal.",
            )
            return

        self.stack.setCurrentIndex(3)
        self._sync_buttons()

        refraction = self.options_page.refraction_value
        opacity = self.options_page.opacity_value
        inner_cmd = (
            f"cd {shlex.quote(str(REPO_DIR))} && "
            f"LIQUID_GLASS_REFRACTION_STRENGTH={refraction} "
            f"LIQUID_GLASS_DOCK_OPACITY={opacity} ./install.sh; "
            f"echo; read -p 'Press Enter to close this window...'"
        )
        args = build_args(inner_cmd)

        self.process = QProcess(self)
        self.process.finished.connect(self.on_install_finished)
        self.process.start(args[0], args[1:])

    def on_install_finished(self):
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
