#!/usr/bin/env python3
"""生成 LxWatch.xcodeproj/project.pbxproj。

用法：在仓库根目录运行 python3 tools/gen_project.py。
UUID 由对象 key 的 SHA-1 前 24 位十六进制生成，保证多次运行结果稳定。
"""
import hashlib
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def uuid_for(key: str) -> str:
    return hashlib.sha1(key.encode()).hexdigest()[:24].upper()


# ---------------------------------------------------------------- 文件清单
# (相对仓库根目录的路径, 所属 target: ios / watch / both / none)
SHARED_SWIFT = [
    "Shared/Models.swift",
    "Shared/Crypto.swift",
    "Shared/Lyrics.swift",
    "Shared/AppSettings.swift",
    "Shared/LxSourceEngine.swift",
    "Shared/PlatformSearch.swift",
    "Shared/ITunesSource.swift",
    "Shared/Player.swift",
    "Shared/SourceStore.swift",
]

IOS_SWIFT = [
    "LxWatch/LxWatchApp.swift",
    "LxWatch/ContentView.swift",
    "LxWatch/SourceImportView.swift",
]

WATCH_SWIFT = [
    "LxWatchWatch/LxWatchWatchApp.swift",
    "LxWatchWatch/WatchComponents.swift",
    "LxWatchWatch/HomeView.swift",
    "LxWatchWatch/SearchView.swift",
    "LxWatchWatch/NowPlayingView.swift",
    "LxWatchWatch/LibraryView.swift",
    "LxWatchWatch/SettingsView.swift",
]

RESOURCES = [
    # (路径, target)
    ("Shared/LxPreload.js", "both"),
    ("LxWatch/Assets.xcassets", "ios"),
    ("LxWatchWatch/Assets.xcassets", "watch"),
]

PLISTS = [
    ("LxWatch/Info.plist", "ios"),
    ("LxWatchWatch/Info.plist", "watch"),
]

TARGETS = {
    "ios": {
        "name": "LxWatch",
        "product_name": "LxWatch",
        "bundle_id": "com.putao.lxwatch",
        "product_type": "com.apple.product-type.application",
        "sdk": "iphoneos",
        "deploy_key": "IPHONEOS_DEPLOYMENT_TARGET",
        "deploy_value": "17.0",
        "device_family": "1,2",
        "infoplist": "LxWatch/Info.plist",
    },
    "watch": {
        "name": "LxWatchWatch",
        "product_name": "LxWatchWatch",
        "bundle_id": "com.putao.lxwatch.watchapp",
        "product_type": "com.apple.product-type.application.watchapp2",
        "sdk": "watchos",
        "deploy_key": "WATCHOS_DEPLOYMENT_TARGET",
        "deploy_value": "10.0",
        "device_family": "4",
        "infoplist": "LxWatchWatch/Info.plist",
    },
}


def main() -> int:
    for path in SHARED_SWIFT + IOS_SWIFT + WATCH_SWIFT:
        full = os.path.join(ROOT, path)
        assert os.path.exists(full), f"缺少源文件: {path}"
    for path, _ in RESOURCES + PLISTS:
        assert os.path.exists(os.path.join(ROOT, path)), f"缺少资源: {path}"

    objs = {}  # uuid -> (isa, fields: list[(key, value-str)])

    def add(isa: str, key: str, fields):
        uid = uuid_for(key)
        assert uid not in objs, f"UUID 冲突: {key}"
        objs[uid] = (isa, fields)
        return uid

    def ref_list(uids):
        return "(" + ", ".join(uids) + ",)" if uids else "()"

    # ---------------------------------------------------------- 文件引用
    all_files = []
    for path in SHARED_SWIFT + IOS_SWIFT + WATCH_SWIFT:
        all_files.append((path, "sourcecode.swift"))
    for path, _ in PLISTS:
        all_files.append((path, "text.plist.xml"))
    all_files.append(("Shared/LxPreload.js", "sourcecode.javascript"))
    all_files.append(("LxWatch/Assets.xcassets", "folder.assetcatalog"))
    all_files.append(("LxWatchWatch/Assets.xcassets", "folder.assetcatalog"))

    file_refs = {}
    for path, last_type in all_files:
        name = os.path.basename(path)
        parent = os.path.dirname(path)
        uid = add("PBXFileReference", f"fileref:{path}", [
            ("lastKnownFileType", last_type),
            ("name", f'"{name}"'),
            ("path", f'"{path}"'),
            ("sourceTree", '"<group>"'),
        ])
        file_refs[path] = uid
        _ = parent

    # 产品引用（.app）
    product_refs = {}
    for tkey, t in TARGETS.items():
        uid = add("PBXFileReference", f"product:{tkey}", [
            ("explicitFileType", '"wrapper.application"'),
            ("includeInIndex", "0"),
            ("path", f'"{t["product_name"]}.app"'),
            ("sourceTree", "BUILT_PRODUCTS_DIR"),
        ])
        product_refs[tkey] = uid

    # ---------------------------------------------------------- BuildFile
    def build_file(path: str, target: str) -> str:
        return add("PBXBuildFile", f"buildfile:{target}:{path}", [
            ("fileRef", file_refs[path]),
        ])

    ios_sources = [build_file(p, "ios") for p in SHARED_SWIFT + IOS_SWIFT]
    watch_sources = [build_file(p, "watch") for p in SHARED_SWIFT + WATCH_SWIFT]
    ios_resources = [build_file("Shared/LxPreload.js", "ios-res"),
                     build_file("LxWatch/Assets.xcassets", "ios-res")]
    watch_resources = [build_file("Shared/LxPreload.js", "watch-res"),
                       build_file("LxWatchWatch/Assets.xcassets", "watch-res")]

    # Embed Watch Content 指向 watch 的 product ref，需要特殊的 build file。
    ios_embed_watch = [add("PBXBuildFile", "buildfile:ios-embed:watchapp", [
        ("fileRef", product_refs["watch"]),
        ("settings", '{ATTRIBUTES = (RemoveHeadersOnCopy, ); }'),
    ])]

    # ---------------------------------------------------------- BuildPhase
    def sources_phase(target: str, files) -> str:
        return add("PBXSourcesBuildPhase", f"phase:sources:{target}", [
            ("buildActionMask", "2147483647"),
            ("files", ref_list(files)),
            ("runOnlyForDeploymentPostprocessing", "0"),
        ])

    def frameworks_phase(target: str) -> str:
        return add("PBXFrameworksBuildPhase", f"phase:frameworks:{target}", [
            ("buildActionMask", "2147483647"),
            ("files", "()"),
            ("runOnlyForDeploymentPostprocessing", "0"),
        ])

    def resources_phase(target: str, files) -> str:
        return add("PBXResourcesBuildPhase", f"phase:resources:{target}", [
            ("buildActionMask", "2147483647"),
            ("files", ref_list(files)),
            ("runOnlyForDeploymentPostprocessing", "0"),
        ])

    ios_sources_phase = sources_phase("ios", ios_sources)
    ios_frameworks_phase = frameworks_phase("ios")
    ios_resources_phase = resources_phase("ios", ios_resources)
    watch_sources_phase = sources_phase("watch", watch_sources)
    watch_frameworks_phase = frameworks_phase("watch")
    watch_resources_phase = resources_phase("watch", watch_resources)

    ios_embed_phase = add("PBXCopyFilesBuildPhase", "phase:embedwatch:ios", [
        ("buildActionMask", "2147483647"),
        ("dstPath", '""'),
        ("dstSubfolderSpec", "16"),
        ("files", ref_list(ios_embed_watch)),
        ("name", '"Embed Watch Content"'),
        ("runOnlyForDeploymentPostprocessing", "0"),
    ])

    # ---------------------------------------------------------- 目标依赖
    watch_proxy = add("PBXContainerItemProxy", "proxy:ios->watch", [
        ("containerPortal", None),  # 填 project uuid，下面回填
        ("proxyType", "1"),
        ("remoteGlobalIDString", None),  # 填 watch target uuid
        ("remoteInfo", '"LxWatchWatch"'),
    ])
    watch_dependency = add("PBXTargetDependency", "dependency:ios->watch", [
        ("targetProxy", watch_proxy),
    ])

    # ---------------------------------------------------------- 配置
    def build_config(name: str, key: str, settings: dict) -> str:
        fields = [("name", f'"{name}"')]
        settings_str = "{\n" + "".join(
            f"\t\t\t\t{k} = {v};\n" for k, v in settings.items()
        ) + "\t\t\t}"
        fields.append(("buildSettings", settings_str))
        return add("XCBuildConfiguration", key, fields)

    def config_list(key: str, debug_uid: str, release_uid: str) -> str:
        return add("XCConfigurationList", key, [
            ("buildConfigurations", ref_list([debug_uid, release_uid])),
            ("defaultConfigurationIsVisible", "0"),
            ("defaultConfigurationName", '"Release"'),
        ])

    common_debug = {
        "DEBUG_INFORMATION_FORMAT": '"dwarf"',
        "GCC_C_LANGUAGE_STANDARD": '"gnu11"',
        "GCC_OPTIMIZATION_LEVEL": '"0"',
        "GCC_PREPROCESSOR_DEFINITIONS": '("DEBUG=1", "$(inherited)", )',
        "MTL_ENABLE_DEBUG_INFO": "INCLUDE_SOURCE",
        "MTL_FAST_MATH": "YES",
        "SWIFT_ACTIVE_COMPILATION_CONDITIONS": '"DEBUG"',
        "SWIFT_OPTIMIZATION_LEVEL": '"-Onone"',
    }
    common_release = {
        "COPY_PHASE_STRIP": "NO",
        "DEBUG_INFORMATION_FORMAT": '"dwarf-with-dsym"',
        "GCC_OPTIMIZATION_LEVEL": '"s"',
        "MTL_ENABLE_DEBUG_INFO": "NO",
        "MTL_FAST_MATH": "YES",
        "SWIFT_COMPILATION_MODE": '"wholemodule"',
        "SWIFT_OPTIMIZATION_LEVEL": '"-O"',
    }
    project_common = {
        "ALWAYS_SEARCH_USER_PATHS": "NO",
        "CLANG_ANALYZER_NONNULL": "YES",
        "CLANG_ANALYZER_NUMBER_OBJECT_CONVERSION": "YES_AGGRESSIVE",
        "CLANG_CXX_LANGUAGE_STANDARD": '"gnu++20"',
        "CLANG_ENABLE_MODULES": "YES",
        "CLANG_ENABLE_OBJC_ARC": "YES",
        "CLANG_ENABLE_OBJC_WEAK": "YES",
        "CLANG_WARN_BLOCK_CAPTURE_AUTORELEASING": "YES",
        "CLANG_WARN_BOOL_CONVERSION": "YES",
        "CLANG_WARN_COMMA": "YES",
        "CLANG_WARN_CONSTANT_CONVERSION": "YES",
        "CLANG_WARN_DEPRECATED_OBJC_IMPLEMENTATIONS": "YES",
        "CLANG_WARN_DIRECT_OBJC_ISA_USAGE": "YES_ERROR",
        "CLANG_WARN_DOCUMENTATION_COMMENTS": "YES",
        "CLANG_WARN_EMPTY_BODY": "YES",
        "CLANG_WARN_ENUM_CONVERSION": "YES",
        "CLANG_WARN_INFINITE_RECURSION": "YES",
        "CLANG_WARN_INT_CONVERSION": "YES",
        "CLANG_WARN_NON_LITERAL_NULL_CONVERSION": "YES",
        "CLANG_WARN_OBJC_IMPLICIT_RETAIN_SELF": "YES",
        "CLANG_WARN_OBJC_LITERAL_CONVERSION": "YES",
        "CLANG_WARN_OBJC_ROOT_CLASS": "YES_ERROR",
        "CLANG_WARN_QUOTED_INCLUDE_IN_FRAMEWORK_HEADER": "YES",
        "CLANG_WARN_RANGE_LOOP_ANALYSIS": "YES",
        "CLANG_WARN_STRICT_PROTOTYPES": "YES",
        "CLANG_WARN_SUSPICIOUS_MOVE": "YES",
        "CLANG_WARN_UNGUARDED_AVAILABILITY": "YES_AGGRESSIVE",
        "CLANG_WARN_UNREACHABLE_CODE": "YES",
        "CLANG_WARN__DUPLICATE_METHOD_MATCH": "YES",
        "COPY_PHASE_STRIP": "NO",
        "ENABLE_STRICT_OBJC_MSGSEND": "YES",
        "GCC_C_LANGUAGE_STANDARD": '"gnu11"',
        "GCC_NO_COMMON_BLOCKS": "YES",
        "GCC_WARN_64_TO_32_BIT_CONVERSION": "YES",
        "GCC_WARN_ABOUT_RETURN_TYPE": "YES_ERROR",
        "GCC_WARN_UNDECLARED_SELECTOR": "YES",
        "GCC_WARN_UNINITIALIZED_AUTOS": "YES_AGGRESSIVE",
        "GCC_WARN_UNUSED_FUNCTION": "YES",
        "GCC_WARN_UNUSED_VARIABLE": "YES",
        "IPHONEOS_DEPLOYMENT_TARGET": '"17.0"',
        "LOCALIZATION_PREFS": '""',
        "MTL_ENABLE_DEBUG_INFO": "YES",
        "MTL_FAST_MATH": "YES",
        "ONLY_ACTIVE_ARCH": "YES",
        "SDKROOT": '"iphoneos"',
        "SWIFT_VERSION": '"5.0"',
        "TARGETED_DEVICE_FAMILY": '"1,2"',
        "WATCHOS_DEPLOYMENT_TARGET": '"10.0"',
    }

    proj_debug = build_config("Debug", "config:project:Debug", {**project_common, **common_debug})
    proj_release = build_config("Release", "config:project:Release", {**project_common, **common_release})
    proj_config_list = config_list("configlist:project", proj_debug, proj_release)

    target_configs = {}
    target_config_lists = {}
    for tkey, t in TARGETS.items():
        base = {
            "ASSETCATALOG_COMPILER_APPICON_NAME": '"AppIcon"',
            "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": '"AccentColor"',
            "CODE_SIGN_STYLE": '"Automatic"',
            "INFOPLIST_FILE": f'"{t["infoplist"]}"',
            "LD_RUNPATH_SEARCH_PATHS": '("$(inherited)", "@executable_path/Frameworks", )',
            "PRODUCT_BUNDLE_IDENTIFIER": f'"{t["bundle_id"]}"',
            "PRODUCT_NAME": f'"$(TARGET_NAME)"',
            "SDKROOT": f'"{t["sdk"]}"',
            "TARGETED_DEVICE_FAMILY": f'"{t["device_family"]}"',
            "SWIFT_VERSION": '"5.0"',
            t["deploy_key"]: f'"{t["deploy_value"]}"',
        }
        if tkey == "watch":
            base["SKIP_INSTALL"] = "YES"
        debug = build_config("Debug", f"config:{tkey}:Debug", {**base, **common_debug})
        release = build_config("Release", f"config:{tkey}:Release", {**base, **common_release})
        target_configs[tkey] = (debug, release)
        target_config_lists[tkey] = config_list(f"configlist:{tkey}", debug, release)

    # ---------------------------------------------------------- NativeTarget
    ios_target = add("PBXNativeTarget", "target:ios", [
        ("buildConfigurationList", target_config_lists["ios"]),
        ("buildPhases", ref_list([ios_sources_phase, ios_frameworks_phase, ios_resources_phase, ios_embed_phase])),
        ("buildRules", "()"),
        ("dependencies", ref_list([watch_dependency])),
        ("name", '"LxWatch"'),
        ("productName", '"LxWatch"'),
        ("productReference", product_refs["ios"]),
        ("productType", '"com.apple.product-type.application"'),
    ])
    watch_target = add("PBXNativeTarget", "target:watch", [
        ("buildConfigurationList", target_config_lists["watch"]),
        ("buildPhases", ref_list([watch_sources_phase, watch_frameworks_phase, watch_resources_phase])),
        ("buildRules", "()"),
        ("dependencies", "()"),
        ("name", '"LxWatchWatch"'),
        ("productName", '"LxWatchWatch"'),
        ("productReference", product_refs["watch"]),
        ("productType", '"com.apple.product-type.application.watchapp2"'),
    ])

    # 回填 proxy 的 project 与 target 引用（project uuid 尚未生成，先占位再替换）。
    # 这里直接修改 objs 记录。
    objs[watch_proxy] = ("PBXContainerItemProxy", [
        ("containerPortal", "__PROJECT_UUID__"),
        ("proxyType", "1"),
        ("remoteGlobalIDString", watch_target),
        ("remoteInfo", '"LxWatchWatch"'),
    ])

    # ---------------------------------------------------------- Group
    def group(key: str, name: str, children, path=None) -> str:
        fields = [("children", ref_list(children)), ("name", f'"{name}"'), ("sourceTree", '"<group>"')]
        if path:
            fields.append(("path", f'"{path}"'))
        return add("PBXGroup", key, fields)

    # 注意：分组不设 path，子文件用“仓库根目录相对路径”解析，避免路径叠加。
    ios_group = group("group:LxWatch", "LxWatch", [
        file_refs["LxWatch/LxWatchApp.swift"],
        file_refs["LxWatch/ContentView.swift"],
        file_refs["LxWatch/SourceImportView.swift"],
        file_refs["LxWatch/Info.plist"],
        file_refs["LxWatch/Assets.xcassets"],
    ])
    watch_group = group("group:LxWatchWatch", "LxWatchWatch", [
        file_refs["LxWatchWatch/LxWatchWatchApp.swift"],
        file_refs["LxWatchWatch/WatchComponents.swift"],
        file_refs["LxWatchWatch/HomeView.swift"],
        file_refs["LxWatchWatch/SearchView.swift"],
        file_refs["LxWatchWatch/NowPlayingView.swift"],
        file_refs["LxWatchWatch/LibraryView.swift"],
        file_refs["LxWatchWatch/SettingsView.swift"],
        file_refs["LxWatchWatch/Info.plist"],
        file_refs["LxWatchWatch/Assets.xcassets"],
    ])
    shared_group = group("group:Shared", "Shared", [
        file_refs[p] for p in SHARED_SWIFT + ["Shared/LxPreload.js"]
    ])
    products_group = group("group:Products", "Products", [
        product_refs["ios"], product_refs["watch"],
    ])
    main_group = group("group:main", "LxWatch", [
        ios_group, watch_group, shared_group, products_group,
    ])

    # ---------------------------------------------------------- Project
    project = add("PBXProject", "project", [
        ("attributes", '{\n\t\t\t\tLastUpgradeCheck = 1600;\n\t\t\t\tTargetAttributes = {\n\t\t\t\t\t'
         + ios_target + ' = {\n\t\t\t\t\t\tCreatedOnToolsVersion = 16.0;\n\t\t\t\t\t\tProvisioningStyle = Automatic;\n\t\t\t\t\t};\n\t\t\t\t\t'
         + watch_target + ' = {\n\t\t\t\t\t\tCreatedOnToolsVersion = 16.0;\n\t\t\t\t\t\tProvisioningStyle = Automatic;\n\t\t\t\t\t};\n\t\t\t\t};\n\t\t\t}'),
        ("buildConfigurationList", proj_config_list),
        ("compatibilityVersion", '"Xcode 14.0"'),
        ("developmentRegion", '"en"'),
        ("hasScannedForEncodings", "0"),
        ("knownRegions", '(en, Base, )'),
        ("mainGroup", main_group),
        ("productRefGroup", products_group),
        ("projectDirPath", '""'),
        ("projectRoot", '""'),
        ("targets", ref_list([ios_target, watch_target])),
    ])

    # 回填 proxy 的 containerPortal。
    isa, fields = objs[watch_proxy]
    objs[watch_proxy] = (isa, [
        (k, project if v == "__PROJECT_UUID__" else v) for k, v in fields
    ])

    # ---------------------------------------------------------- 序列化
    def render_value(value) -> str:
        if value is None:
            return '""'
        return value

    lines = []
    lines.append("// !$*UTF8*$!")
    lines.append("{")
    lines.append("\tarchiveVersion = 1;")
    lines.append("\tclasses = {")
    lines.append("\t};")
    lines.append("\tobjectVersion = 56;")
    lines.append("\tobjects = {")
    for uid in sorted(objs):
        isa, fields = objs[uid]
        lines.append(f"\t\t{uid} = {{")
        lines.append(f"\t\t\tisa = {isa};")
        for k, v in fields:
            lines.append(f"\t\t\t{k} = {render_value(v)};")
        lines.append("\t\t};")
    lines.append("\t};")
    lines.append(f"\trootObject = {project};")
    lines.append("}")

    out_dir = os.path.join(ROOT, "LxWatch.xcodeproj")
    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, "project.pbxproj")
    with open(out_path, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    print(f"已生成 {out_path}（{len(objs)} 个对象）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
