#!/usr/bin/env python3
"""Graphical front end for install.sh. Run it as the normal user on Gentoo's live desktop ISO."""
import json
import re
import subprocess
import sys
import threading
from pathlib import Path

import gi

gi.require_version("Adw", "1")
gi.require_version("Gtk", "4.0")
from gi.repository import Adw, GLib, GObject, Gtk  # noqa: E402

HERE = Path(__file__).resolve().parent
INITS = [("systemd", "systemd"), ("OpenRC", "openrc")]
KERNELS = [("CachyOS (fastest)", "cachyos"), ("Gentoo", "gentoo")]
DESKTOPS = [("Hyprland (Wayland)", "hyprland"), ("OXWM (X11)", "oxwm"), ("Both, choose at login", "both")]
SHELLS = [("Noctalia", "noctalia"), ("DarkShadowShell", "darkshadow"), ("Waybar (simple)", "waybar")]
MODES = [("Erase the whole disk", "erase"), ("Install next to other systems, in free space", "free"),
         ("Continue an installation that stopped", "resume")]
# What the install button asks for each of them: heading, text and button.
QUESTIONS = {
    "erase": ("Erase this disk?", "Everything on {} will be permanently deleted.", "Erase and install"),
    "free": ("Install into free space?", "Two new partitions will be created in the largest free area of {}. "
                                         "Nothing else on it changes.", "Install"),
    "resume": ("Continue the installation?", "The installation on {} continues with the settings you chose before.",
               "Continue"),
}
LANGUAGES = [
    ("English (US)", "en_US"), ("English (UK)", "en_GB"), ("Deutsch", "de_DE"), ("Español", "es_ES"),
    ("Français", "fr_FR"), ("Italiano", "it_IT"), ("Nederlands", "nl_NL"), ("Polski", "pl_PL"),
    ("Português (Brasil)", "pt_BR"), ("Svenska", "sv_SE"),
]


def list_disks(lsblk):
    """Installable disks as (label, path). Leaves out the live USB stick and anything else in use."""
    def in_use(device):
        return any(device.get("mountpoints") or []) or any(map(in_use, device.get("children", [])))

    return [
        (f"{d['size'] / 1000**3:.0f} GB {(d['model'] or 'disk').strip()} ({d['path']})", d["path"])
        for d in lsblk["blockdevices"]
        if d["type"] == "disk" and not d["ro"] and d["size"] >= 40 * 1024**3 and not in_use(d)
        and not d["path"].startswith("/dev/zram")
    ]


def list_keyboards(lst):
    """(name, code) pairs from the "! layout" section of xkeyboard-config's evdev.lst."""
    section = lst.split("! layout\n", 1)[1].split("\n!", 1)[0]
    rows = [line.split(None, 1) for line in section.splitlines() if line.strip()]
    return sorted((name, code) for code, name in rows if re.fullmatch("[a-z]+", code) and code != "custom")


def input_error(username, password, repeat, host, root=None, root_repeat=None):
    """What to fix in the form, or None. root is None when root gets the user's password, and username is None
    when the installation that continues already has one."""
    if username is not None and not re.fullmatch(r"[a-z][a-z0-9_-]{0,30}", username):
        return "The username must start with a lowercase letter and use only a-z, 0-9, - and _."
    if not password:
        return "Choose a password."
    if password != repeat:
        return "The two passwords are different."
    if root is not None and not root:
        return "Choose a root password, or use the same one."
    if root != root_repeat:
        return "The two root passwords are different."
    if not re.fullmatch(r"[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?", host):
        return "The computer name can only use letters, numbers and hyphens."
    return None


def system_problem():
    """Why this computer cannot run the result, checked before anything is changed."""
    if not Path("/sys/firmware/efi").exists():
        return "This computer started in legacy BIOS mode. Turn on UEFI boot in its firmware settings."
    secure_boot = next(Path("/sys/firmware/efi/efivars").glob("SecureBoot-*"), None)
    if secure_boot and secure_boot.read_bytes()[-1] == 1:
        return "Secure Boot is on, and the CachyOS kernel is not signed for it. Turn it off in the firmware settings."
    # The part of x86-64-v3 that separates it from older processors.
    if not {"avx2", "bmi2", "fma", "movbe"} <= set(Path("/proc/cpuinfo").read_text().split()):
        return "This processor is too old. It needs AVX2 (Intel from 2013, AMD from 2015)."
    return None


class Window(Adw.ApplicationWindow):
    def __init__(self, app):
        super().__init__(application=app, title="Install Gentoo", default_width=720, default_height=820)
        self.toasts = Adw.ToastOverlay()
        self.stack = Gtk.Stack(transition_type=Gtk.StackTransitionType.CROSSFADE)
        self.toasts.set_child(self.stack)
        view = Adw.ToolbarView(content=self.toasts)
        view.add_top_bar(Adw.HeaderBar())
        self.set_content(view)

        problem = system_problem()
        if problem:
            self.show_status("dialog-warning-symbolic", "Gentoo cannot be installed yet", problem)
            return
        self.stack.add_named(self.build_form(), "form")
        self.stack.add_named(self.build_progress(), "progress")

    # --- settings page

    def combo(self, group, title, choices, selected=None, search=False):
        row = Adw.ComboRow(title=title, model=Gtk.StringList.new([label for label, _ in choices]))
        if search:
            row.set_expression(Gtk.PropertyExpression.new(Gtk.StringObject, None, "string"))
            row.set_enable_search(True)
        values = [value for _, value in choices]
        row.set_selected(values.index(selected) if selected in values else 0)
        row.value = lambda: values[row.get_selected()] if values else None
        group.add(row)
        return row

    def entry(self, group, title, secret=False):
        row = (Adw.PasswordEntryRow if secret else Adw.EntryRow)(title=title)
        group.add(row)
        return row

    def build_form(self):
        page = Adw.PreferencesPage()

        def group(title, description=None):
            result = Adw.PreferencesGroup(title=title, description=description)
            page.add(result)
            return result

        lsblk = subprocess.run(
            ["lsblk", "--json", "--bytes", "-o", "PATH,TYPE,SIZE,MODEL,RO,MOUNTPOINTS"],
            check=True, capture_output=True, text=True).stdout
        self.disks = list_disks(json.loads(lsblk))
        disk = group("Disk", "To install next to Windows or another Linux, first shrink a partition to leave at "
                             "least 40 GB of free space. Existing partitions are not changed.")
        self.disk = self.combo(disk, "Install to", self.disks or [("No suitable disk found", None)])
        self.mode = self.combo(disk, "How", MODES)

        account = group("You")
        self.username = self.entry(account, "Username")
        self.password = self.entry(account, "Password", secret=True)
        self.repeat = self.entry(account, "Repeat password", secret=True)
        self.same_root = Adw.SwitchRow(title="Use the same password for root", active=True,
                                       subtitle="Root is the administrator account.")
        account.add(self.same_root)
        self.root = self.entry(account, "Root password", secret=True)
        self.root_repeat = self.entry(account, "Repeat root password", secret=True)
        for row in (self.root, self.root_repeat):
            self.same_root.bind_property("active", row, "visible",
                                         GObject.BindingFlags.SYNC_CREATE | GObject.BindingFlags.INVERT_BOOLEAN)
        self.host = self.entry(account, "Computer name")
        self.host.set_text("gentoo")

        zones = sorted(re.findall(r"^Z (\S+)", Path("/usr/share/zoneinfo/tzdata.zi").read_text(), re.M))
        layouts = next(Path("/usr/share").glob("*/rules/evdev.lst"), Path("/usr/share/X11/xkb/rules/evdev.lst"))
        region = group("Region")
        self.language = self.combo(region, "Language", LANGUAGES)
        self.keyboard = self.combo(region, "Keyboard", list_keyboards(layouts.read_text()), "us", search=True)
        self.timezone = self.combo(region, "Timezone", [(z.replace("_", " "), z) for z in zones],
                                   "America/New_York", search=True)

        system = group("System")
        self.desktop = self.combo(system, "Desktop", DESKTOPS)
        self.shell = self.combo(system, "Hyprland shell", SHELLS)
        self.shell.set_subtitle("The bar, app launcher, Wi-Fi menu, notifications and lock screen")
        self.desktop.connect("notify::selected", lambda *_: self.shell.set_sensitive(self.desktop.value() != "oxwm"))
        self.kernel = self.combo(system, "Kernel", KERNELS)
        self.init = self.combo(system, "Init system", INITS)
        self.init.set_subtitle("Starts everything when the computer turns on. If unsure, keep systemd.")
        self.gaming = Adw.SwitchRow(
            title="Gaming apps", subtitle="Steam, CachyOS Proton, Lutris, Heroic, Discord, MangoHud and GameMode. "
                                          "Several GB, downloaded in the background after the first start.")
        system.add(self.gaming)

        def show_choices(*_):
            for part in (self.username, self.host, region, system):
                part.set_visible(self.mode.value() != "resume")
        self.mode.connect("notify::selected", show_choices)

        button = Gtk.Button(label="Install", halign=Gtk.Align.CENTER, css_classes=["suggested-action", "pill"])
        button.connect("clicked", self.confirm)
        group("").add(button)
        return page

    def confirm(self, _button):
        error = "No suitable disk was found." if not self.disk.value() else input_error(
            None if self.mode.value() == "resume" else self.username.get_text(),
            self.password.get_text(), self.repeat.get_text(), self.host.get_text(), *self.root_passwords())
        if error:
            self.toasts.add_toast(Adw.Toast(title=error, timeout=6))
            return
        heading, body, label = QUESTIONS[self.mode.value()]
        dialog = Adw.AlertDialog(heading=heading, body=body.format(self.disk.get_selected_item().get_string()))
        dialog.add_response("cancel", "Cancel")
        dialog.add_response("install", label)
        dialog.set_response_appearance("install", Adw.ResponseAppearance.DESTRUCTIVE
                                       if self.mode.value() == "erase" else Adw.ResponseAppearance.SUGGESTED)
        dialog.set_default_response("cancel")
        dialog.set_close_response("cancel")
        dialog.connect("response", lambda _d, response: response == "install" and self.start(self.read_form()))
        dialog.present(self)

    def root_passwords(self):
        return (None, None) if self.same_root.get_active() else (self.root.get_text(), self.root_repeat.get_text())

    # --- progress page

    def build_progress(self):
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=18,
                      margin_top=24, margin_bottom=24, margin_start=24, margin_end=24)
        self.step = Gtk.Label(label="Starting", css_classes=["title-2"], wrap=True)
        self.bar = Gtk.ProgressBar()
        self.log = Gtk.TextView(editable=False, monospace=True, cursor_visible=False,
                                wrap_mode=Gtk.WrapMode.WORD_CHAR)
        for widget in (self.step, self.bar, Gtk.ScrolledWindow(child=self.log, vexpand=True, css_classes=["card"])):
            box.append(widget)
        self.again = Gtk.Button(label="Try again", halign=Gtk.Align.CENTER, visible=False,
                                css_classes=["suggested-action", "pill"])
        self.again.connect("clicked", lambda _b: self.start(self.settings))
        box.append(self.again)
        return box

    def read_form(self):
        return {
            "DISK": self.disk.value(), "MODE": self.mode.value(), "INIT": self.init.value(), "KERNEL": self.kernel.value(),
            "DESKTOP": self.desktop.value(), "DESKTOP_SHELL": self.shell.value(),
            "GAMING": "yes" if self.gaming.get_active() else "no",
            "USERNAME": self.username.get_text(), "HOST": self.host.get_text(),
            "TIMEZONE": self.timezone.value(), "LOCALE": self.language.value() + ".UTF-8",
            "XKB": self.keyboard.value(),
        }

    def start(self, settings):
        self.settings = settings
        password = self.password.get_text()
        passwords = f"{password}\n{self.root_passwords()[0] or password}\n"
        self.stack.set_visible_child_name("progress")
        self.again.set_visible(False)
        self.bar.set_visible(True)
        self.running = True
        self.connect("close-request", lambda _w: self.running)  # closing would kill the install halfway
        self.get_application().inhibit(
            self, Gtk.ApplicationInhibitFlags.SUSPEND | Gtk.ApplicationInhibitFlags.IDLE, "Installing Gentoo")
        GLib.timeout_add(150, self.pulse)
        threading.Thread(target=self.install, args=(settings, passwords), daemon=True).start()

    def pulse(self):
        self.bar.pulse()
        return self.running

    def install(self, settings, passwords):
        process = subprocess.Popen(
            ["sudo", "env", *(f"{k}={v}" for k, v in settings.items()), "bash", str(HERE / "install.sh")],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace")
        process.stdin.write(passwords)
        process.stdin.close()
        error = "The log above shows what went wrong."
        for line in process.stdout:
            if line.startswith("ERROR: "):
                error = line.removeprefix("ERROR: ").strip()
            if line.startswith("==> Installing the Gentoo base system"):
                settings["MODE"] = "resume"  # from here on, trying again continues
            GLib.idle_add(self.add_line, line)
        GLib.idle_add(self.finish, process.wait() == 0, error)

    def add_line(self, line):
        if line.startswith("==> "):
            self.step.set_label(line[4:].strip())
        text = self.log.get_buffer()
        text.insert(text.get_end_iter(), line)
        self.log.scroll_to_mark(text.create_mark(None, text.get_end_iter(), False), 0, False, 0, 0)

    def finish(self, worked, error):
        self.running = False
        if worked:
            self.show_status("emblem-ok-symbolic", "Gentoo is installed",
                             "Remove the USB stick when the computer restarts.", restart=True)
        else:
            self.bar.set_visible(False)
            self.again.set_visible(True)
            self.step.set_label("The installation stopped: " + error)

    def show_status(self, icon, title, description, restart=False):
        page = Adw.StatusPage(icon_name=icon, title=title, description=description)
        if restart:
            button = Gtk.Button(label="Restart", halign=Gtk.Align.CENTER, css_classes=["suggested-action", "pill"])
            button.connect("clicked", lambda _b: subprocess.run(["sudo", "reboot"]))
            page.set_child(button)
        self.stack.add_named(page, "status")
        self.stack.set_visible_child_name("status")


def self_test():
    disk = {"path": "/dev/sda", "type": "disk", "size": 500 * 1000**3, "model": "SSD", "ro": False, "mountpoints": [None]}
    usb = {**disk, "path": "/dev/sdb", "children": [{"mountpoints": ["/mnt/cdrom"]}]}
    small = {**disk, "path": "/dev/sdc", "size": 8 * 1000**3}
    assert [path for _, path in list_disks({"blockdevices": [disk, usb, small]})] == ["/dev/sda"]
    lst = "! model\n  pc105  Generic\n\n! layout\n  us   English (US)\n  de   German\n\n! variant\n  chr  us: Cherokee\n"
    assert list_keyboards(lst) == [("English (US)", "us"), ("German", "de")]
    assert input_error("sam", "pw", "pw", "laptop") is None
    assert input_error(None, "pw", "pw", "laptop") is None
    assert input_error("", "pw", "pw", "laptop")
    for bad in [("Sam", "pw", "pw", "a"), ("sam", "", "", "a"), ("sam", "a", "b", "a"), ("sam", "a", "a", "my pc")]:
        assert input_error(*bad)
    assert input_error("sam", "pw", "pw", "laptop", "root", "root") is None
    for bad in [("", ""), ("a", "b")]:
        assert input_error("sam", "pw", "pw", "laptop", *bad)
    print("ok")


if __name__ == "__main__":
    if sys.argv[1:] == ["--self-test"]:
        self_test()
    else:
        app = Adw.Application(application_id="io.github.wcif.GentooAutoInstaller")
        app.connect("activate", lambda a: Window(a).present())
        app.run()
