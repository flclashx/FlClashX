{
  description = "FlClashX, a fork of FlClash - a multi-platform proxy client based on ClashMeta";

  # Flutter 3.50.3 is the floor: pubspec.lock wants >=3.47.2 and the app is
  # built and tested against 3.50.x upstream. 3.50.0/3.50.1 deadlock presenting
  # to the Wayland subsurface renderer (flutter#196529, fixed in 3.50.2 by
  # #197353); 3.50.3 also carries the subsurface scaling fix (#198030). Stable
  # nixpkgs' best Flutter is 3.41.9, so use this nixos-unstable snapshot.
  inputs.nixpkgs.url = "github:nixos/nixpkgs/23bf3288d87fd6d46b0f2ef6e7050b770839f5d6";

  # So `nix run github:flclashx/FlClashX` substitutes the build instead of
  # compiling Flutter, Go and Rust. Nix asks before honouring these, since a
  # flake's substituters are untrusted by default.
  nixConfig = {
    extra-substituters = [ "https://flclashx.cachix.org" ];
    extra-trusted-public-keys = [
      "flclashx.cachix.org-1:X0ddlkCjBiP2DflSgy9RvwbtYfWi/vWdsyzhlYgBVEY="
    ];
  };

  outputs =
    { self, nixpkgs }:
    let
      systems = [ "x86_64-linux" ];
      eachSystem = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
    in
    {
      packages = eachSystem (
        pkgs:
        let
          flclashx = pkgs.callPackage ./nix/package.nix { };
        in
        {
          default = flclashx;
          inherit flclashx;
          inherit (flclashx) core helper rustApi;
        }
      );

      # Ships the Helper as a systemd unit. The app installs that unit itself on
      # other distributions, but /etc/systemd/system is read-only on NixOS.
      nixosModules.default = import ./nix/nixos-module.nix { inherit self; };
      nixosModules.flclashx = self.nixosModules.default;

      # For `nixpkgs.overlays = [ flclashx.overlays.default ]`.
      overlays.default =
        final: prev:
        let
          flclashx = final.callPackage ./nix/package.nix { };
        in
        {
          inherit flclashx;
          inherit (flclashx) core helper rustApi;
        };

      # `nix/pubspec.lock.json` is a plain conversion of `pubspec.lock`, which
      # Nix cannot parse itself. Nothing ties the two together automatically, so
      # compare them: a stale copy would quietly build against older dependency
      # versions than `flutter pub get` resolves.
      checks = eachSystem (pkgs: {
        pubspec-lock-in-sync =
          pkgs.runCommand "pubspec-lock-in-sync" { nativeBuildInputs = [ pkgs.yq-go ]; }
            ''
              yq eval --output-format=json --prettyPrint ${./pubspec.lock} > converted.json
              if ! diff -u ${./nix/pubspec.lock.json} converted.json; then
                echo "nix/pubspec.lock.json is out of date; regenerate it with refresh-pubspec-lock from the dev shell" >&2
                exit 1
              fi
              touch $out
            '';
      });

      # Enough to re-run the build's native tooling by hand; the Dart and Rust
      # dependencies still come from the vendored derivations, not from network.
      devShells = eachSystem (pkgs: {
        default = pkgs.mkShell {
          packages = with pkgs; [
            flutter
            go
            cargo
            rustc
            clang
            cmake
            ninja
            pkg-config
            gtk3
            libayatana-appindicator
          ];

          env.NIX_FLUTTER_PUB_DART = "${pkgs.flutter.dart}/bin/dart";

          shellHook = ''
            # Keep nix/pubspec.lock.json in step with pubspec.lock after any
            # dependency change; the pubspec-lock-in-sync check fails otherwise.
            refresh-pubspec-lock() {
              ${pkgs.yq-go}/bin/yq eval --output-format=json --prettyPrint \
                pubspec.lock > nix/pubspec.lock.json
            }
            export -f refresh-pubspec-lock
          '';
        };
      });

      formatter = eachSystem (pkgs: pkgs.nixfmt);
    };
}
