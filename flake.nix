{
  description = "Development environment for Google Photos Takeout Helper Neo";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs = { self, nixpkgs }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "x86_64-darwin"
        "aarch64-darwin"
      ];
      forAllSystems = nixpkgs.lib.genAttrs systems;
    in
    {
      devShells = forAllSystems (system:
        let
          pkgs = import nixpkgs { inherit system; };
        in
        {
          default = pkgs.mkShell {
            name = "gpth-neo-dev";

            packages = with pkgs; [
              dart # Dart SDK (pubspec requires >=3.11.0 <4.0.0)
              exiftool # Required for metadata writing (non-JPEG formats need it)
              p7zip # 7z extractor for large Zip64 archives
              unzip # Extract .zip Takeout archives
              gnutar # Extract .tgz / .tar Takeout archives
              jq # Inspect/debug Takeout .json metadata
              git # Needed by `dart pub get` for git-hosted dependencies
            ] ++ pkgs.lib.optionals pkgs.stdenv.isLinux [
              # Helpful for Linux desktop/file-picker behavior during manual testing
              pkg-config
            ];

            shellHook = ''
              echo "gpth-neo dev shell"
              echo "Dart: $(dart --version 2>&1 | head -n 1)"
              echo "ExifTool: $(exiftool -ver 2>/dev/null || echo 'not found')"
              echo ""
              echo "Common commands:"
              echo "  dart pub get"
              echo "  dart test"
              echo "  dart analyze"
              echo "  dart format ."
              echo "  dart run bin/gpth.dart --help"
              echo "  dart compile exe bin/gpth.dart -o gpth"
            '';
          };
        });
    };
}
