{
  description = "Moonlight client for Scarlet";

  nixConfig = {
    extra-substituters = [ "https://scarlet-rust-toolchain.cachix.org" ];
    extra-trusted-public-keys = [
      "scarlet-rust-toolchain.cachix.org-1:p+coBExi0nNTIvWF/oM9H9/1/GhwFtqGZ2Vs+4pYl6o="
    ];
  };

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    # The Scarlet toolchain and its Cargo builder.
    scarlet-rust-toolchain.url = "github:petitstrawberry/scarlet-rust-nix/4fc8f51c28700bcdf99d3e6a9df8efe7345ccef7";
    scarlet-sdk = {
      url = "github:petitstrawberry/scarlet-sdk";
      flake = false;
    };
  };

  outputs = { self, nixpkgs, scarlet-rust-toolchain, scarlet-sdk }:
    let
      supportedSystems = [ "x86_64-linux" "aarch64-linux" "x86_64-darwin" "aarch64-darwin" ];
      forAllSystems = f: nixpkgs.lib.genAttrs supportedSystems (system: f system);
      mkSystem = system:
        let
          pkgs = import nixpkgs { inherit system; };
          rustToolchain = scarlet-rust-toolchain.packages.${system}.scarlet-rust-toolchain;
          rustPlatform = pkgs.makeRustPlatform { cargo = rustToolchain; rustc = rustToolchain; };
          imageTools = [ pkgs.coreutils pkgs.e2fsprogs pkgs.mtools ];
          nativeTools = [ pkgs.cmake pkgs.llvmPackages.clang pkgs.llvmPackages.libclang pkgs.pkg-config ];
          cargo-scarlet-plugin-limine = rustPlatform.buildRustPackage {
            pname = "cargo-scarlet-plugin-limine";
            version = "0.1.0";
            src = scarlet-sdk;
            buildAndTestSubdir = "cargo-scarlet-plugin-limine";
            cargoLock.lockFile = "${scarlet-sdk}/Cargo.lock";
            nativeBuildInputs = [ pkgs.makeWrapper ];
            postInstall = ''
              wrapProgram "$out/bin/cargo-scarlet-plugin-limine" \
                --prefix PATH : ${pkgs.lib.makeBinPath ([ pkgs.git ] ++ imageTools)}
            '';
          };
          runtimeTools = [ rustToolchain cargo-scarlet-plugin-limine pkgs.git pkgs.curl ] ++ nativeTools ++ imageTools;
          cargo-scarlet = rustPlatform.buildRustPackage {
            pname = "cargo-scarlet";
            version = "0.1.0";
            src = scarlet-sdk;
            buildAndTestSubdir = "cargo-scarlet";
            cargoLock.lockFile = "${scarlet-sdk}/Cargo.lock";
            nativeBuildInputs = [ pkgs.makeWrapper ];
            nativeCheckInputs = imageTools ++ [ pkgs.curl ];
            postInstall = ''
              wrapProgram "$out/bin/cargo-scarlet" \
                --prefix PATH : ${pkgs.lib.makeBinPath runtimeTools} \
                --set CARGO_NET_GIT_FETCH_WITH_CLI true \
                --set SCARLET_CACHED_RUST_TOOLCHAIN ${rustToolchain} \
                --set SCARLET_RUST_TOOLCHAIN ${rustToolchain}
            '';
          };
          # Scarlet artifacts, for Scarlet images to compose:
          #
          #   scarlet-aarch64  bin/moonlight
          #   scarlet-riscv64  bin/moonlight
          src = pkgs.lib.fileset.toSource {
            root = ./.;
            fileset = pkgs.lib.fileset.unions [
              ./.cargo
              ./Cargo.toml
              ./Cargo.lock
              ./LICENSE
              ./licenses
              ./moonlight
              ./moonlight-control
              ./moonlight-sys
              ./third_party
            ];
          };
          scarlet = arch: target: scarlet-rust-toolchain.lib.buildRustPackage {
            inherit pkgs src target;
            name = "moonlight-scarlet-${arch}";
            cargoHash = "sha256-bzH/h+HsMVbWwoLVrEWZGApnAr9lHBIX7M0VOAvAmGU=";
            # The ring fork generates its C headers only in a Git checkout,
            # which a vendored Git source no longer is.
            vendorFixup = ''
              for ring in $vendor/source-git-*/ring-*; do touch "$ring/.git"; done
            '';
            package = "moonlight";
            bins = [ "moonlight" ];
            postInstall = ''
              mkdir -p $out/share/licenses/moonlight
              cp ${src}/LICENSE ${src}/licenses/* $out/share/licenses/moonlight/
            '';
          };
          scarlet-aarch64 = scarlet "aarch64" "aarch64-unknown-scarlet";
          scarlet-riscv64 = scarlet "riscv64" "riscv64gc-unknown-scarlet";
        in {
          packages = { inherit cargo-scarlet cargo-scarlet-plugin-limine scarlet-aarch64 scarlet-riscv64; default = cargo-scarlet; };
          devShell = pkgs.mkShell {
            packages = runtimeTools;
            shellHook = ''
              export CARGO_NET_GIT_FETCH_WITH_CLI=true
              export SCARLET_CACHED_RUST_TOOLCHAIN=${rustToolchain}
              export SCARLET_RUST_TOOLCHAIN=${rustToolchain}
              export LIBCLANG_PATH=${pkgs.llvmPackages.libclang.lib}/lib
            '';
          };
        };
    in {
      packages = forAllSystems (system: (mkSystem system).packages);
      devShells = forAllSystems (system: { default = (mkSystem system).devShell; });
    };
}
