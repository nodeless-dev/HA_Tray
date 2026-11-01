application = defines["app"]
background = defines["background"]

format = "UDZO"
filesystem = "HFS+"
compression_level = 9

files = [application]
symlinks = {"Applications": "/Applications"}
# Do not set Finder's extension-hidden bit on the signed bundle. That bit is
# stored as com.apple.FinderInfo on the app itself and makes strict code-sign
# verification fail after the app is copied out of the disk image.
hide_extensions = []

show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False

window_rect = ((160, 140), (640, 410))
default_view = "icon-view"
arrange_by = None
show_icon_preview = True
text_size = 14
icon_size = 128
icon_locations = {
    "HA Tray.app": (165, 215),
    "Applications": (475, 215),
}
