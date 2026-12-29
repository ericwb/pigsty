# dmgbuild settings for Pigsty's installer disk image: the usual Mac layout,
# Pigsty.app on the left, an Applications shortcut on the right, and an arrow
# background (scripts/make-dmg-background.swift). Run via scripts/make-dmg.sh.
import os.path

app = defines["app"]            # path to the built Pigsty.app
root = defines["root"]          # repo root

format = "UDZO"
filesystem = "HFS+"
files = [(app, "Pigsty.app")]
symlinks = {"Applications": "/Applications"}
icon = os.path.join(root, "build", "AppIcon.icns")   # the mounted volume's icon
# No hide_extensions: it tags the app with Finder info, which breaks its signature
# under strict checking.

background = os.path.join(root, "assets", "dmg", "background.tiff")
window_rect = ((200, 120), (640, 400))
default_view = "icon-view"
show_toolbar = False
show_status_bar = False
show_pathbar = False
show_sidebar = False
show_tab_view = False
show_icon_preview = False
include_icon_view_settings = True
arrange_by = None
icon_size = 128
text_size = 13
label_pos = "bottom"
icon_locations = {"Pigsty.app": (170, 190), "Applications": (470, 190)}
