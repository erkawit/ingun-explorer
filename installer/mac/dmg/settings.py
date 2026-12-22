# Look of the disk image, read by dmgbuild (pip install dmgbuild).
import os
app = defines["app"]
files = [(app, "IngUn Explorer.app")]
icon = os.path.join(app, "Contents/Resources/AppIcon.icns")
format = "ULFO"
background = defines["here"] + "/background.png"
window_rect = ((200, 200), (600, 400))
default_view = "icon-view"
show_status_bar = show_tab_view = show_toolbar = show_pathbar = show_sidebar = False
icon_size = 128
text_size = 13
icon_locations = {"IngUn Explorer.app": (300, 160)}
