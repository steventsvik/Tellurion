#if os(macOS)
import AppKit
import Foundation

/// Blender, run without its window on a scene an agent wrote. The scene is a Python script, so
/// it runs in a macOS sandbox: it can write only in the project's "out" folder and Blender's own,
/// can't read your files, terminals or keychain, has no network, and can't open, start, stop or
/// type into anything. macOS has no way to hide other programs' arguments from it.
enum StudioBlender {
    enum Mode: String { case draft, final, spin, blend }

    private static let turn = NSLock()

    struct Job {
        var mode: Mode
        /// The version's own copy of the script.
        var script: URL
        var camera: String?
        var width = 1280
        var height = 720
        var samples = 128
        var frames = 96
    }

    struct Info: Codable, Equatable {
        var ok: Bool?
        var error: String?
        var cameras: [String]?
        var camera: String?
        var objects: Int?
        var faces: Int?
    }

    static let runner = #"""
    # Runs a Studio scene in Blender, started by Tellurion inside a macOS sandbox: it can write
    # only in the project's "out" folder, and has no network.
    import bpy, json, math, os, sys, traceback
    from mathutils import Matrix, Vector

    job = json.loads(os.environ["STUDIO_JOB"])
    out, info = job["out"], {}


    def done(**more):
        info.update(more)
        with open(os.path.join(out, "info.json"), "w") as file:
            json.dump(info, file)


    def scene_objects(scene):
        return [o for o in scene.objects if o.type in {"MESH", "CURVE", "SURFACE", "FONT", "META"} and not o.hide_render]


    def bounds(scene):
        points = [o.matrix_world @ Vector(c) for o in scene_objects(scene) for c in o.bound_box]
        if not points:
            return Vector((0, 0, 0)), 2.0
        low = Vector([min(p[i] for p in points) for i in range(3)])
        high = Vector([max(p[i] for p in points) for i in range(3)])
        return (low + high) / 2, max((high - low).length / 2, 0.01)


    def main():
        os.chdir(job["work"])
        bpy.ops.wm.read_factory_settings(use_empty=True)
        with open(job["script"]) as file:
            source = file.read()
        try:
            exec(compile(source, "scene.py", "exec"), {"__name__": "__main__", "__file__": "scene.py"})
        except BaseException as error:
            lines = [f"line {f.lineno}: {f.name}" for f in traceback.extract_tb(error.__traceback__) if f.filename == "scene.py"]
            if isinstance(error, SyntaxError):
                lines = [f"line {error.lineno}"]
            return done(error=f"{type(error).__name__}: {error} ({', '.join(lines[-3:])})"[:1500])
        scene = bpy.context.scene
        bpy.context.view_layer.update()
        if not scene_objects(scene):
            return done(error="The scene is empty: scene.py made nothing that can be seen.")
        middle, radius = bounds(scene)
        cameras = [o for o in scene.objects if o.type == "CAMERA"]
        if not cameras:
            data = bpy.data.cameras.new("View")
            camera = bpy.data.objects.new("View", data)
            scene.collection.objects.link(camera)
            away = Vector((0.8, -1.2, 0.6)).normalized()
            camera.location = middle + away * radius * 2.8
            camera.rotation_euler = (-away).to_track_quat("-Z", "Y").to_euler()
            data.clip_end = max(1000, radius * 20)
            cameras = [camera]
            bpy.context.view_layer.update()
        names = [c.name for c in cameras]
        wanted = job.get("camera")
        camera = next((c for c in cameras if c.name == wanted), scene.camera if scene.camera in cameras else cameras[0])
        scene.camera = camera
        faces = 0
        graph = bpy.context.evaluated_depsgraph_get()
        for o in scene_objects(scene)[:3000]:
            try:
                mesh = o.evaluated_get(graph).to_mesh()
                faces += len(mesh.polygons) if mesh else 0
            except RuntimeError:
                pass
        info.update(cameras=names, camera=camera.name, objects=len(scene_objects(scene)), faces=faces)

        render = scene.render
        render.resolution_x, render.resolution_y, render.resolution_percentage = job["width"], job["height"], 100
        render.image_settings.file_format = "PNG"
        render.use_compositing = render.use_sequencer = False
        mode = job["mode"]
        if mode == "blend":
            bpy.ops.file.pack_all()
            bpy.ops.wm.save_as_mainfile(filepath=os.path.join(out, "scene.blend"))
            return done(ok=True)
        if mode == "final":
            scene.render.engine = "CYCLES"
            cycles = scene.cycles
            cycles.samples, cycles.use_denoising, cycles.use_adaptive_sampling = job["samples"], True, True
            try:
                prefs = bpy.context.preferences.addons["cycles"].preferences
                prefs.compute_device_type = "METAL"
                prefs.get_devices()
                for device in prefs.devices:
                    device.use = device.type != "CPU"
                cycles.device = "GPU"
            except Exception:
                cycles.device = "CPU"
        else:
            for engine in ("BLENDER_EEVEE", "BLENDER_EEVEE_NEXT"):
                try:
                    scene.render.engine = engine
                    break
                except TypeError:
                    continue
            for name, value in (("use_raytracing", mode == "draft"), ("taa_render_samples", 32 if mode == "draft" else 16)):
                if hasattr(scene.eevee, name):
                    setattr(scene.eevee, name, value)
        if mode == "spin":
            start, count = camera.matrix_world.copy(), job["frames"]
            # Parents and constraints would pull the camera back.
            camera.parent = None
            camera.constraints.clear()
            camera.animation_data_clear()
            for frame in range(count):
                turn = Matrix.Translation(middle) @ Matrix.Rotation(2 * math.pi * frame / count, 4, "Z") @ Matrix.Translation(-middle)
                camera.matrix_world = turn @ start
                render.filepath = os.path.join(out, "frames", f"{frame:04d}.png")
                bpy.ops.render.render(write_still=True)
            return done(ok=True, frames=count)
        render.filepath = os.path.join(out, "picture.png")
        bpy.ops.render.render(write_still=True)
        if mode == "draft" and job.get("model"):
            try:
                # A curve would arrive as a bare line, without its thickness.
                view = bpy.context.evaluated_depsgraph_get()
                for thing in [o for o in bpy.context.scene.objects if o.type in {"CURVE", "SURFACE", "FONT", "META"} and not o.hide_render]:
                    solid = bpy.data.objects.new(thing.name + " solid", bpy.data.meshes.new_from_object(thing.evaluated_get(view)))
                    solid.matrix_world = thing.matrix_world.copy()
                    bpy.context.scene.collection.objects.link(solid)
                    thing.hide_render = True
                    thing.hide_set(True)
                bpy.ops.wm.usd_export(filepath=os.path.join(out, "scene.usdz"), export_animation=False, export_hair=False,
                                      export_cameras=True, export_lights=False, convert_orientation=True,
                                      export_global_forward_selection="NEGATIVE_Z", export_global_up_selection="Y")
            except Exception as error:
                info["model_error"] = str(error)[:300]
        done(ok=True)


    try:
        main()
    except BaseException as error:
        done(error=f"Blender couldn't draw it: {type(error).__name__}: {error}"[:1500])
    """#

    static let sandbox = #"""
    (version 1)
    (allow default)
    (deny network*)
    (deny lsopen)
    (deny appleevent-send)
    (deny job-creation)
    (deny mach-lookup (global-name "com.apple.pasteboard.1") (global-name "com.apple.coreservices.appleevents") (global-name-prefix "com.apple.lsd.") (global-name "com.apple.tccd") (global-name "com.apple.tccd.system") (global-name "com.apple.SecurityServer") (global-name "com.apple.securityd.xpc"))
    (deny user-preference-write)
    (deny user-preference-read)
    (allow user-preference-read (preference-domain "kCFPreferencesAnyApplication") (preference-domain "org.blenderfoundation.blender"))
    (deny hid-control)
    (deny signal)
    (allow signal (target self))
    (deny process-info* (target others))
    (deny process-fork)
    (deny process-exec*)
    (allow process-exec* (subpath (param "BLENDER")))
    (deny file-write*)
    (allow file-write* (subpath (param "OUT")) (subpath (param "HOME")) (subpath "/dev"))
    (deny file-read* (subpath "/Users") (subpath "/Volumes") (subpath "/private/tmp") (subpath "/private/var/folders") (subpath "/private/var/tmp") (subpath "/opt") (subpath "/usr/local"))
    (allow file-read-metadata)
    (allow file-read* (subpath (param "BLENDER")) (subpath (param "PROJECT")) (subpath (param "HOME")) (literal (param "RUNNER")))
    (deny file-read* file-write* file-ioctl (regex #"^/dev/(tty|pty|ptmx|console)"))
    """#

    /// The most of an error that goes on: it's the scene's own words, and it can say anything.
    static let errorLimit = 1500

    /// Where Blender is, if it's on this Mac.
    static func find(in folders: [String] = ["/Applications", NSHomeDirectory() + "/Applications"]) -> URL? {
        folders.map { URL(fileURLWithPath: $0).appendingPathComponent("Blender.app") }
            .first { FileManager.default.isExecutableFile(atPath: $0.appendingPathComponent("Contents/MacOS/Blender").path) }
    }

    /// Runs one job to its end. Off the main thread. What it made is left in the project's
    /// "out" folder, which is emptied first.
    /// `root` and `sandbox` are the Studio's own except in tests.
    static func run(_ job: Job, folder: URL, blender: URL, handle: StudioRun, root: URL = StudioStore.root, sandbox: String = StudioBlender.sandbox) -> Info {
        // One at a time: each uses the whole graphics chip, and the folder they keep it ready in.
        while !turn.lock(before: Date().addingTimeInterval(0.5)) {
            if handle.isStopped { return Info(error: "Stopped.") }
        }
        defer { turn.unlock() }
        if handle.isStopped { return Info(error: "Stopped.") }
        func real(_ url: URL) -> String { ConflictPaths.real(url.path) ?? url.path }
        let files = FileManager.default
        let out = folder.appendingPathComponent("out", isDirectory: true)
        let home = root.appendingPathComponent("blender", isDirectory: true)
        let tool = root.appendingPathComponent("runner.py")
        do {
            try empty(out)
            try StudioStore.own(out)
            try ready(home)
            try Data(runner.utf8).write(to: tool, options: .atomic)
        } catch {
            return Info(error: "The Studio's folder couldn't be written: \(error.localizedDescription)")
        }
        // By their names in folders a scene can't write in, never by where they lead: a scene
        // that left a link here would choose what the next one may write in.
        let place = real(folder) + "/out", kept = real(root) + "/blender"
        var ask: [String: Any] = ["mode": job.mode.rawValue, "out": place, "work": real(folder.appendingPathComponent("work")), "script": real(job.script),
                                  "width": job.width, "height": job.height, "samples": job.samples, "frames": job.frames, "model": job.mode == .draft]
        ask["camera"] = job.camera
        guard let data = try? JSONSerialization.data(withJSONObject: ask), let text = String(bytes: data, encoding: .utf8) else { return Info(error: "The job couldn't be written.") }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
        process.arguments = ["-D", "BLENDER=" + real(blender), "-D", "OUT=" + place, "-D", "HOME=" + kept, "-D", "PROJECT=" + real(folder),
                             "-D", "RUNNER=" + real(tool), "-p", sandbox, real(blender) + "/Contents/MacOS/Blender",
                             "--background", "--factory-startup", "--disable-autoexec", "--python", real(tool)]
        process.environment = ["HOME": kept, "BLENDER_USER_RESOURCES": kept + "/user", "TMPDIR": place, "USER": NSUserName(),
                               "PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8", "STUDIO_JOB": text]
        // The first final render makes Blender build its GPU code, which takes minutes.
        let ended = handle.run(process, limit: job.mode == .draft ? 180 : 3600)
        if handle.isStopped { return Info(error: "Stopped.") }
        // Still the folder that was made for it, and not a link the scene put there.
        guard real(out) == place, (try? files.attributesOfItem(atPath: out.path))?[.type] as? FileAttributeType == .typeDirectory else {
            return Info(error: "The scene replaced its own folder, so nothing was taken from it.")
        }
        guard let read = StudioStore.regular(out.appendingPathComponent("info.json"), most: 1_000_000),
              var info = try? JSONDecoder().decode(Info.self, from: Data(contentsOf: read)) else {
            return Info(error: ended.timedOut ? "Blender took too long, so it was stopped." : "Blender stopped without drawing anything (exit \(ended.status)).")
        }
        info.error = info.error.map { String($0.prefix(errorLimit)) }
        info.camera = info.camera.map { ScheduledGitHub.line($0, limit: 80) }
        return info
    }

    /// Takes `folder` away with all that's in it, and says so when it can't: what an earlier
    /// scene left must not pass for this one's.
    private static func empty(_ folder: URL) throws {
        do { try FileManager.default.removeItem(at: folder) } catch CocoaError.fileNoSuchFile {}
    }

    /// The folder every scene's Blender keeps its graphics code in. Whatever Blender would run
    /// or read as settings at its start goes: one project's scene could have left it for another's.
    static func ready(_ home: URL) throws {
        let user = home.appendingPathComponent("user", isDirectory: true)
        try StudioStore.own(home)
        try StudioStore.own(user)
        for part in ["scripts", "extensions", "config", "datafiles"] { try empty(user.appendingPathComponent(part, isDirectory: true)) }
    }

    /// Opens a scene in Blender's window, where there's no sandbox: Python kept in the file
    /// stays off unless you allow it there, whatever Blender's settings say.
    @MainActor static func open(_ scene: URL, in blender: URL) {
        let settings = NSWorkspace.OpenConfiguration()
        settings.arguments = openArguments(scene)
        settings.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: blender, configuration: settings) { _, error in
            guard let error else { return }
            DispatchQueue.main.async { Studio.shared.problem = "Blender couldn't be opened: \(error.localizedDescription)" }
        }
    }

    static func openArguments(_ scene: URL) -> [String] { ["--disable-autoexec", scene.path] }
}
#endif
