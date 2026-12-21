extends CanvasLayer
# MEDIA button: shows photos, GIFs and .ogv videos, and lets Scag react.

const CACHE = "user://media_cache"
const MAX_W = 720
const MAX_BYTES = 150000000

var btn: Button
var panel: PanelContainer
var still: TextureRect
var video: VideoStreamPlayer
var status: Label
var dialog: FileDialog
var thread: Thread
var cancel := false
var job := 0
var frames := []
var delays := []
var frame := 0
var wait := 0.0

func _ready() -> void:
    layer = 127
    process_mode = Node.PROCESS_MODE_ALWAYS
    DirAccess.make_dir_recursive_absolute(CACHE)
    var th := Theme.new()
    th.default_font_size = 28
    btn = _button("MEDIA", _toggle, th)
    btn.size = Vector2(170, 90)
    add_child(btn)

    panel = PanelContainer.new()
    panel.theme = th
    panel.visible = false
    panel.position = Vector2(40, 140)
    add_child(panel)
    var box := VBoxContainer.new()
    panel.add_child(box)

    var top := HBoxContainer.new()
    box.add_child(top)
    var title := Label.new()
    title.text = "MEDIA  (drag here)"
    title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    title.mouse_filter = Control.MOUSE_FILTER_STOP
    title.gui_input.connect(_drag_panel)
    top.add_child(title)
    top.add_child(_button("CLOSE", _toggle, th))

    var view := Control.new()
    view.custom_minimum_size = Vector2(600, 480)
    view.clip_contents = true
    box.add_child(view)
    still = TextureRect.new()
    still.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
    still.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
    still.size = view.custom_minimum_size
    view.add_child(still)
    video = VideoStreamPlayer.new()
    video.expand = true
    video.loop = true
    view.add_child(video)

    status = Label.new()
    status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    status.custom_minimum_size = Vector2(600, 0)
    status.text = "Photos, GIFs and .ogv videos"
    box.add_child(status)
    var row := HBoxContainer.new()
    box.add_child(row)
    if DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE):
        row.add_child(_button("PICK FILE", _pick_native, th))
    row.add_child(_button("APP FOLDER", _pick_app, th))

    dialog = FileDialog.new()
    dialog.theme = th
    dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
    dialog.access = FileDialog.ACCESS_USERDATA
    dialog.file_selected.connect(open_file)
    add_child(dialog)

func _button(text: String, action: Callable, th: Theme) -> Button:
    var b := Button.new()
    b.text = text
    b.theme = th
    b.custom_minimum_size = Vector2(150, 80)
    b.pressed.connect(action)
    return b

# Used by the character script so taps on this UI do not poke Scag.
func covers(point: Vector2) -> bool:
    if dialog.visible or btn.get_global_rect().has_point(point):
        return true
    return panel.visible and panel.get_global_rect().has_point(point)

func _toggle() -> void:
    panel.visible = not panel.visible
    if not panel.visible:
        _clear()

func _drag_panel(event: InputEvent) -> void:
    if event is InputEventMouseMotion and event.button_mask != 0:
        var limit := get_viewport().get_visible_rect().size - panel.size
        panel.position = (panel.position + event.relative).clamp(Vector2.ZERO, limit.max(Vector2.ZERO))

func _pick_native() -> void:
    var err := DisplayServer.file_dialog_show("Pick a file", "", "", false,
        DisplayServer.FILE_DIALOG_MODE_OPEN_FILE, PackedStringArray(), _native_done)
    if err != OK:
        status.text = "Picker failed (%d). Use APP FOLDER." % err

func _native_done(ok: bool, paths: PackedStringArray, _filter: int) -> void:
    if ok and paths.size() > 0:
        open_file.call_deferred(paths[0])

func _pick_app() -> void:
    var vs := get_viewport().get_visible_rect().size
    dialog.popup_centered(Vector2i(vs * 0.85))

func _clear() -> void:
    job += 1
    cancel = true
    if thread:
        thread.wait_to_finish()
        thread = null
    cancel = false
    frames.clear()
    delays.clear()
    frame = 0
    still.texture = null
    video.stop()
    video.stream = null
    video.visible = false

func _kind(head: PackedByteArray) -> String:
    var h := head.hex_encode()
    if h.begins_with("47494638"):
        return "gif"
    if h.begins_with("89504e47"):
        return "png"
    if h.begins_with("ffd8ff"):
        return "jpg"
    if h.begins_with("52494646") and h.substr(16, 8) == "57454250":
        return "webp"
    if h.begins_with("424d"):
        return "bmp"
    if h.begins_with("4f676753"):
        return "ogv"
    if h.substr(8, 8) == "66747970":
        return "heic" if h.substr(16, 4) == "6865" or h.substr(16, 4) == "6d69" else "mp4"
    return ""

func open_file(path: String) -> void:
    _clear()
    var file := FileAccess.open(path, FileAccess.READ)
    if file == null:
        status.text = "Could not open that file."
        return
    if file.get_length() > MAX_BYTES:
        status.text = "That file is over 150 MB."
        return
    var data := file.get_buffer(file.get_length())
    file.close()
    var kind := _kind(data.slice(0, 16))
    if kind == "" and path.get_extension().to_lower() == "tga":
        kind = "tga"
    if kind == "mp4":
        status.text = "MP4/MOV cannot play here. Convert it to .ogv."
        _react("file_general")
    elif kind == "heic":
        status.text = "HEIC is not supported. Save it as JPG."
        _react("file_general")
    elif kind == "ogv":
        _play_video(data)
    elif kind == "gif":
        status.text = "Decoding GIF..."
        thread = Thread.new()
        thread.start(_decode_gif.bind(data, job))
        _react("file_gif")
    elif kind != "":
        var img := Image.new()
        var err: int = img.call("load_%s_from_buffer" % kind, data)
        if err != OK:
            status.text = "That photo is damaged."
            return
        still.texture = ImageTexture.create_from_image(img)
        status.text = "%d x %d" % [img.get_width(), img.get_height()]
        _react("file_image")
    else:
        status.text = "Unsupported file type."
        _react("file_general")

func _play_video(data: PackedByteArray) -> void:
    var path := CACHE + "/video.ogv"
    var out := FileAccess.open(path, FileAccess.WRITE)
    if out == null:
        status.text = "Could not save the video."
        return
    out.store_buffer(data)
    out.close()
    var stream := VideoStreamTheora.new()
    stream.file = path
    video.stream = stream
    video.visible = true
    video.play()
    status.text = "Playing video"
    _react("file_video")

func _react(key: String) -> void:
    var who = Globals.character
    if who and who.dialogue_controller:
        var dc = who.dialogue_controller
        dc.play_random_line_from_collection(dc.collections[key])

func _process(delta: float) -> void:
    var vs := get_viewport().get_visible_rect().size
    btn.position = Vector2(vs.x - 190, vs.y - 440)
    if video.visible:
        var tex := video.get_video_texture()
        if tex and tex.get_width() > 0:
            var area := Vector2(600, 480)
            var src := Vector2(tex.get_size())
            video.size = src * minf(area.x / src.x, area.y / src.y)
            video.position = (area - video.size) / 2.0
    if frames.size() > 1:
        wait -= delta
        if wait <= 0.0:
            frame = (frame + 1) % frames.size()
            still.texture = frames[frame]
            wait = delays[frame]

func _add_frame(img: Image, delay: float, id: int) -> void:
    if id != job:
        return
    frames.append(ImageTexture.create_from_image(img))
    delays.append(delay)
    if frames.size() == 1:
        still.texture = frames[0]
        wait = delay
    status.text = "GIF frames: %d" % frames.size()

func _gif_end(message: String, id: int) -> void:
    if id == job and message != "":
        status.text = message

# Runs on a background thread.
func _decode_gif(d: PackedByteArray, id: int) -> void:
    var n := d.size()
    if n < 14:
        _gif_end.call_deferred("That GIF is damaged.", id)
        return
    var w := d.decode_u16(6)
    var h := d.decode_u16(8)
    if w < 1 or h < 1 or w * h > 4000000:
        _gif_end.call_deferred("That GIF is too large.", id)
        return
    var p := 13
    var global_pal := PackedByteArray()
    if d[10] & 0x80:
        var size := 3 * (2 << (d[10] & 7))
        global_pal = d.slice(p, p + size)
        p += size
    var canvas := PackedByteArray()
    canvas.resize(w * h * 4)
    var trans := -1
    var disposal := 0
    var delay := 0.1
    var used := 0
    var count := 0
    while p < n and not cancel:
        var block := d[p]
        p += 1
        if block == 0x21 and p < n:
            if d[p] == 0xF9 and p + 5 < n:
                var flags := d[p + 2]
                disposal = (flags >> 2) & 7
                var cs := d.decode_u16(p + 3)
                delay = cs / 100.0 if cs > 1 else 0.1
                trans = d[p + 5] if flags & 1 else -1
            p += 1
            while p < n and d[p] != 0:
                p += d[p] + 1
            p += 1
        elif block == 0x2C and p + 9 < n:
            var x := d.decode_u16(p)
            var y := d.decode_u16(p + 2)
            var fw := d.decode_u16(p + 4)
            var fh := d.decode_u16(p + 6)
            var flags := d[p + 8]
            p += 9
            var pal := global_pal
            if flags & 0x80:
                var size := 3 * (2 << (flags & 7))
                pal = d.slice(p, p + size)
                p += size
            if p >= n or fw * fh > 4000000:
                break
            var min_bits := d[p]
            p += 1
            var packed := PackedByteArray()
            while p < n and d[p] != 0:
                packed.append_array(d.slice(p + 1, p + 1 + d[p]))
                p += d[p] + 1
            p += 1
            if min_bits < 2 or min_bits > 8:
                break
            var pixels := _lzw(packed, min_bits, fw * fh)
            var before := canvas.duplicate() if disposal == 3 else PackedByteArray()
            var rows := PackedInt32Array()
            if flags & 0x40:
                for pass_info in [[0, 8], [4, 8], [2, 4], [1, 2]]:
                    rows.append_array(PackedInt32Array(range(pass_info[0], fh, pass_info[1])))
            else:
                rows = PackedInt32Array(range(fh))
            var src := 0
            for row in rows:
                for col in fw:
                    var index := pixels[src]
                    src += 1
                    if index == trans or index * 3 + 2 >= pal.size():
                        continue
                    if x + col >= w or y + row >= h:
                        continue
                    var o := ((y + row) * w + x + col) * 4
                    canvas[o] = pal[index * 3]
                    canvas[o + 1] = pal[index * 3 + 1]
                    canvas[o + 2] = pal[index * 3 + 2]
                    canvas[o + 3] = 255
            if cancel:
                break
            var img := Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, canvas)
            if w > MAX_W:
                img.resize(MAX_W, maxi(1, h * MAX_W / w))
            used += img.get_width() * img.get_height() * 4
            if used > MAX_BYTES:
                _gif_end.call_deferred("Long GIF: showing the first %d frames." % count, id)
                return
            _add_frame.call_deferred(img, delay, id)
            count += 1
            if disposal == 2:
                for row in range(y, mini(y + fh, h)):
                    for col in range(x, mini(x + fw, w)):
                        canvas.encode_u32((row * w + col) * 4, 0)
            elif disposal == 3:
                canvas = before
            trans = -1
            disposal = 0
            delay = 0.1
        else:
            break
    if count == 0:
        _gif_end.call_deferred("That GIF is damaged.", id)

func _lzw(data: PackedByteArray, min_bits: int, total: int) -> PackedByteArray:
    var out := PackedByteArray()
    out.resize(total)
    var prefix := PackedInt32Array()
    var suffix := PackedByteArray()
    var first := PackedByteArray()
    var length := PackedInt32Array()
    prefix.resize(4096)
    suffix.resize(4096)
    first.resize(4096)
    length.resize(4096)
    var clear := 1 << min_bits
    for i in clear:
        suffix[i] = i
        first[i] = i
        length[i] = 1
    var bits := min_bits + 1
    var next := clear + 2
    var prev := -1
    var buffer := 0
    var have := 0
    var pos := 0
    var written := 0
    while written < total:
        while have < bits and pos < data.size():
            buffer |= data[pos] << have
            have += 8
            pos += 1
        if have < bits:
            break
        var code := buffer & ((1 << bits) - 1)
        buffer >>= bits
        have -= bits
        if code == clear:
            bits = min_bits + 1
            next = clear + 2
            prev = -1
            continue
        if code == clear + 1 or code > next or (prev < 0 and code >= clear):
            break
        if prev >= 0 and next < 4096:
            prefix[next] = prev
            first[next] = first[prev]
            suffix[next] = first[code] if code < next else first[prev]
            length[next] = length[prev] + 1
            next += 1
            if next == (1 << bits) and bits < 12:
                bits += 1
        var at := written + length[code] - 1
        var c := code
        for i in length[code]:
            if at < total:
                out[at] = suffix[c]
            at -= 1
            c = prefix[c]
        written += length[code]
        prev = code
    return out

func _exit_tree() -> void:
    cancel = true
    if thread:
        thread.wait_to_finish()
