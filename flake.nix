{
  description = "Development shell for the termui";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
  };

  outputs =
    { nixpkgs, ... }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-darwin"
      ];
      sys-config =
        system:
        let
          pkgs = import nixpkgs { inherit system; };

          isLinux = pkgs.stdenv.hostPlatform.isLinux;
          isLinuxX64 = system == "x86_64-linux";

          flutterPkg = if isLinuxX64 then pkgs.callPackage ./flutter.nix { } else pkgs.flutter;

          mkShell = pkgs.mkShell.override {
            stdenv = pkgs.clangStdenv;
          };

          runtimeInputs = pkgs.lib.optionals isLinux [
            pkgs.alsa-lib
            pkgs.gtk3
            pkgs.libepoxy
            pkgs.libGL
            pkgs.librsvg
            pkgs.vulkan-loader
            pkgs.xz
          ];

          buildInputs =
            runtimeInputs
            ++ pkgs.lib.optionals isLinux [
              pkgs.pcre2
              pkgs.util-linux
            ];

          # Dart's native-asset hooks runner strips CMAKE_* and PKG_CONFIG_PATH
          # from the environment while preserving PATH. Wrapping cmake ensures
          # hook builds (e.g. termui_audio's SoLoud/ALSA CMake build) still
          # locate Nix-provided libraries and headers.
          cmakePkg =
            if isLinux then
              let
                cmakePrefixPath = pkgs.lib.makeSearchPath "" (
                  map pkgs.lib.getLib buildInputs ++ map pkgs.lib.getDev buildInputs
                );
                pkgConfigPath = pkgs.lib.makeSearchPath "lib/pkgconfig" (map pkgs.lib.getDev buildInputs);
              in
              pkgs.writeShellScriptBin "cmake" ''
                export CMAKE_PREFIX_PATH="${cmakePrefixPath}''${CMAKE_PREFIX_PATH:+:$CMAKE_PREFIX_PATH}"
                export PKG_CONFIG_PATH="${pkgConfigPath}''${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
                exec ${pkgs.cmake}/bin/cmake "$@"
              ''
            else
              pkgs.cmake;

        in
        {
          packages.${system} = {
            flutter = flutterPkg;
          }
          // pkgs.lib.optionalAttrs isLinuxX64 {
            flutter-engine = flutterPkg.engine;
            flutter-engine-source = flutterPkg.engineSource;
          };

          devShells.${system}.default = mkShell {
            name = "termui-dev";

            nativeBuildInputs = [
              cmakePkg
              pkgs.ninja
              pkgs.pkg-config
            ];

            inherit buildInputs;

            packages = [
              flutterPkg # and thus dart
              pkgs.git
              pkgs.python3
            ]
            ++ pkgs.lib.optionals isLinux [
              # Provides `eglinfo` for `flutter doctor` GPU driver checks on Linux.
              pkgs.mesa-demos
            ]
            ++ pkgs.lib.optionals isLinuxX64 [
              pkgs.gdb
              pkgs.heaptrack
            ];

            FLUTTER_ROOT = "${flutterPkg}";
            LD_LIBRARY_PATH = if isLinux then pkgs.lib.makeLibraryPath runtimeInputs else null;
            shellHook = ''
              export PATH="$HOME/.pub-cache/bin:$PATH"
            '';
          };
        };
    in
    builtins.foldl' nixpkgs.lib.recursiveUpdate { } (map sys-config systems);
}
