{
  lib,
  stdenv,
  fetchurl,
  unzip,
  buildGoModule,
  rustPlatform,
  flutter,
  imagemagick,
  yq-go,
  copyDesktopItems,
  makeDesktopItem,
  autoPatchelfHook,
  pkg-config,
  gtk3,
  glib,
  libayatana-appindicator,
}:

let
  pname = "flclashx";

  # Nix cannot parse YAML, so find the one line a field lives on and keep the
  # capture the pattern names. The pattern is anchored at the line start so an
  # indented key of the same name under `dependencies:` cannot match.
  yamlField =
    file: pattern:
    let
      lines = lib.splitString "\n" (builtins.readFile file);
      matching = builtins.filter (line: builtins.match pattern line != null) lines;
    in
    builtins.head (builtins.match pattern (builtins.head matching));

  # The Dart side learns both through --dart-define and the Core embeds its
  # version through ldflags, so read them out of the files that already own them
  # instead of repeating them here. pubspec.yaml carries a build number after
  # `+`, which setup.dart drops before filling APP_VERSION.
  version = yamlField ../pubspec.yaml "version: *([0-9]+\\.[0-9]+\\.[0-9]+)\\+(.*)";
  coreVersion = yamlField ../build_config.yaml "core_version: *(v.*)";

  # buildDartApplication derives the root package's Dart language version from
  # pubspec.lock's `sdks.dart` (>=3.13.2, so 3.13), but pub derives it from
  # pubspec.yaml's `environment.sdk` (>=3.10.0, so 3.10). The gap is not
  # cosmetic: 3.13 turned `final` in a parameter list into an error, and
  # lib/views/profiles/custom/{groups,rules}.dart still use it, so the build
  # fails without this. Read the constraint back out of pubspec.yaml so the two
  # cannot drift apart.
  rootSdkConstraint = yamlField ../pubspec.yaml "[[:space:]]+sdk: *'(.*)'[[:space:]]*";

  # pubspec.yaml declares a `rust_api` hook that builds the cdylib and a `setup`
  # hook that builds the Core and the Helper. Neither toolchain exists in the
  # sandbox, so both are built here and the two hooks are switched off.
  #
  # `sqlite3`'s hook has no configuration in the repo, so its default -- fetch a
  # prebuilt binary from GitHub -- is unusable too. Point it at a source
  # amalgamation, the way the repo's own macOS CI does.
  sqliteAmalgamation = stdenv.mkDerivation {
    pname = "sqlite-amalgamation";
    version = "3530400";

    src = fetchurl {
      url = "https://sqlite.org/2026/sqlite-amalgamation-3530400.zip";
      hash = "sha256-HnHd+ThJxqbs9YuCfAaSBz0t1+5AGWFYBo97KfQi6H0=";
    };

    nativeBuildInputs = [ unzip ];

    dontConfigure = true;
    dontBuild = true;

    # unpackPhase has already moved us into sqlite-amalgamation-3530400.
    installPhase = ''
      runHook preInstall
      mkdir -p $out/sqlite-amalgamation-3530400
      cp -r . $out/sqlite-amalgamation-3530400/
      runHook postInstall
    '';
  };

  core = buildGoModule {
    pname = "${pname}-core";
    inherit version;

    src = ../core;

    vendorHash = "sha256-FL7q/bwUaJ9SkjAXRarRS98fP2zeV4wkcjSQFk+60ac=";

    subPackages = [ "cmd/core" ];

    env.CGO_ENABLED = 0;

    # mihomo copies constant.Version into package-level vars during init, so
    # only the linker reaches every reader.
    ldflags = [
      "-w"
      "-s"
      "-X github.com/metacubex/mihomo/constant.Version=${coreVersion}"
    ];

    tags = [ "with_gvisor" ];

    postInstall = ''
      mv $out/bin/core $out/bin/FlClashCore
    '';

    meta = {
      description = "The FlClash Core, FlClashX's mihomo build";
      mainProgram = "FlClashCore";
    };
  };

  # Replaces libclash/linux/FlClashXHelperService and manifest.json, which the
  # `setup` hook builds together. build.rs bakes the Core's hash in through
  # CORE_SHA256, and the app and the Helper both re-check that hash against
  # manifest.json before a Core may run. Reading it off the finished Core here
  # keeps the binary and the manifest from drifting.
  helper = rustPlatform.buildRustPackage {
    pname = "${pname}-helper";
    inherit version;

    src = ../services/helper;

    cargoHash = "sha256-M7m+rs96S4CkQK/mnJ+5IcHXQKMl3Yp2bovdpwc+Nn4=";

    env.CORE_NAME = "FlClashCore";

    preBuild = ''
      export CORE_SHA256=$(sha256sum ${core}/bin/FlClashCore | cut -d' ' -f1)
    '';

    postInstall = ''
      mv $out/bin/helper $out/bin/FlClashXHelperService
      printf '{"coreSha256":"%s"}\n' "$CORE_SHA256" > $out/manifest.json
    '';

    # The Helper's tests spawn processes and assume an installed unit.
    doCheck = false;

    meta = {
      description = "The FlClashX Helper, which starts the Core with the privileges TUN mode needs";
      mainProgram = "FlClashXHelperService";
    };
  };

  # Replaces lib/librust_api.so, which the `rust_api` hook builds and registers
  # as a native asset.
  rustApi = rustPlatform.buildRustPackage {
    pname = "${pname}-rust-api";
    inherit version;

    src = ../plugins/rust_api;

    cargoRoot = "rust";
    buildAndTestSubdir = "rust";

    cargoHash = "sha256-5ie8iNeumnThUHet6BULxlqEygVfbE+YoZ9SQxk9Lrc=";

    doCheck = false;

    meta.description = "The FlClashX flutter_rust_bridge library";
  };
in
flutter.buildFlutterApplication {
  inherit pname version;

  src = ../.;

  # buildDartApplication takes the root package's Dart language version from
  # `sdks.dart` in this lock file (>=3.13.2, so 3.13), but pub reads it from
  # pubspec.yaml's `environment.sdk` (>=3.10.0, so 3.10). The difference is not
  # cosmetic: 3.13 turned `final` in a parameter list into an error, and
  # lib/views/profiles/custom/{groups,rules}.dart still use it. Read the
  # constraint from pubspec.yaml so this keeps matching whatever pub would do.
  pubspecLock = (lib.importJSON ./pubspec.lock.json) // {
    sdks = (lib.importJSON ./pubspec.lock.json).sdks // {
      dart = rootSdkConstraint;
    };
  };

  # Pub cannot record these itself.
  gitHashes = {
    launch_at_startup = "sha256-vr679QsLuIYyW9gaAHA4Uya4f6spWHViijDJSEnfrPw=";
  };

  # APP_ENV picks the stable bundle id (com.follow.clashx) rather than a
  # pre-release's, and both versions fill the About pane and the UA.
  flutterBuildFlags = [
    "--dart-define=APP_ENV=stable"
    "--dart-define=APP_VERSION=${version}"
    "--dart-define=CORE_VERSION=${coreVersion}"
  ];

  # flutter_rust_bridge opens librust_api.so with dlopen from inside
  # libflutter_linux_gtk.so, which resolves through the caller's RUNPATH and
  # LD_LIBRARY_PATH -- not the executable's. Put the bundled lib/ (librust_api.so
  # and libsqlite3.so) on LD_LIBRARY_PATH, the way the AppImage launcher does.
  extraWrapProgramArgs = [
    "--prefix"
    "LD_LIBRARY_PATH"
    ":"
    "${builtins.placeholder "out"}/app/${pname}/lib"
  ];

  nativeBuildInputs = [
    copyDesktopItems
    autoPatchelfHook
    yq-go
    imagemagick
  ];

  buildInputs = [
    gtk3
    glib
    libayatana-appindicator
  ];

  postPatch = ''
    # Bare `yq` here is Python yq, which buildDartApplication puts on PATH; only
    # mikefarah's understands `-i` with a jq-style expression.
    yq=${lib.getExe yq-go}
    $yq -i '
      .hooks.user_defines.setup.build_assets = false |
      .hooks.user_defines.rust_api.build_assets = false |
      .hooks.user_defines.sqlite3.source = "source" |
      .hooks.user_defines.sqlite3.path = "${sqliteAmalgamation}/sqlite-amalgamation-3530400/sqlite3.c"
    ' pubspec.yaml
    $yq -e '.hooks.user_defines.setup.build_assets == false' pubspec.yaml
    $yq -e '.hooks.user_defines.rust_api.build_assets == false' pubspec.yaml
    $yq -e '.hooks.user_defines.sqlite3.source == "source"' pubspec.yaml
  '';

  # linux/CMakeLists.txt installs these three from libclash/linux during
  # flutter_assemble, which runs inside buildPhase.
  preBuild = ''
    mkdir -p libclash/linux
    cp ${core}/bin/FlClashCore libclash/linux/FlClashCore
    cp ${helper}/bin/FlClashXHelperService libclash/linux/FlClashXHelperService
    cp ${helper}/manifest.json libclash/linux/manifest.json
  '';

  postInstall = ''
    # Beside the executable the app resolves corePath/helperPath from, and in
    # the lib/ dir extraWrapProgramArgs puts on LD_LIBRARY_PATH so dlopen finds it.
    install -Dm755 ${rustApi}/lib/librust_api.so $out/app/${pname}/lib/librust_api.so

    # installPhase symlinks every top-level bundle file into bin/, but
    # dartFixupHook wraps everything it finds there as if it were a Dart
    # executable, which fails on manifest.json and would put a shell script in
    # front of the Core. Nothing launches these by name; the app addresses them
    # relative to its own resolved path.
    rm -f $out/bin/FlClashCore $out/bin/FlClashXHelperService $out/bin/manifest.json

    mkdir -p $out/share/icons/hicolor/512x512/apps
    magick assets/images/icon.png -resize 512x512 \
      $out/share/icons/hicolor/512x512/apps/${pname}.png
  '';

  # fixupPhase strips the binaries after installPhase, and the Helper refuses to
  # spawn a Core whose SHA256 disagrees with manifest.json. The two only match
  # because the Core arrives already stripped; if a future nixpkgs starts
  # rewriting it, fail the build here instead of shipping an app whose TUN mode
  # silently degrades to the direct-Core path.
  postFixup = ''
    expected=$(sed -n 's/.*"coreSha256":"\([0-9a-f]*\)".*/\1/p' $out/app/${pname}/manifest.json)
    actual=$(sha256sum $out/app/${pname}/FlClashCore | cut -d' ' -f1)
    if [ "$expected" != "$actual" ]; then
      echo "manifest.json records $expected, but the bundled Core hashes to $actual" >&2
      exit 1
    fi
  '';

  desktopItems = [
    (makeDesktopItem {
      name = pname;
      exec = "FlClashX %U";
      icon = pname;
      desktopName = "FlClashX";
      genericName = "Proxy client";
      comment = "Proxy client based on ClashMeta, simple and easy to use";
      categories = [ "Network" ];
      keywords = [
        "FlClashX"
        "Clash"
        "ClashMeta"
        "Proxy"
      ];
      startupWMClass = "FlClashX";
      mimeTypes = [
        "x-scheme-handler/clash"
        "x-scheme-handler/clashmeta"
        "x-scheme-handler/flclash"
        "x-scheme-handler/flclashx"
        "x-scheme-handler/clashx"
      ];
    })
  ];

  passthru = {
    inherit
      core
      helper
      rustApi
      coreVersion
      ;
  };

  meta = {
    description = "Proxy client based on ClashMeta, simple and easy to use";
    homepage = "https://github.com/flclashx/FlClashX";
    license = lib.licenses.gpl3Plus;
    mainProgram = "FlClashX";
    platforms = [ "x86_64-linux" ];
  };
}
