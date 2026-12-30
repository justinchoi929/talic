# 由 dmgbuild 注入 defines，只打包经过验证的 Talic.app。
app = defines["app"]
files = [app]
symlinks = {"Applications": "/Applications"}
icon = app + "/Contents/Resources/Talic.icns"
background = defines["background"]
format = "UDZO"
filesystem = "HFS+"
window_rect = ((260, 160), (580, 330))
icon_locations = {"Talic.app": (146, 146), "Applications": (434, 146)}
icon_size = 112
text_size = 13
show_icon_preview = True
default_view = "icon-view"
