{
  description = "aither: local machine learning tools";
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/2786a2a72088ecf32aea5b3ec52099e6a7cff78f";

  outputs =
    { self, nixpkgs }:
    let
      eachSystem = nixpkgs.lib.genAttrs [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ];
    in
    {
      packages = eachSystem (system: rec {
        aither = nixpkgs.legacyPackages.${system}.callPackage ./package.nix { };
        default = aither;
      });
      devShells = eachSystem (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in
        {
          default = pkgs.mkShell {
            packages = with pkgs; [
              cargo
              clippy
              rustc
              rustfmt
              cargo-deny
              python3
            ];
          };
          # Match Priory's Quint 0.35.0 and Rust evaluator 0.8.0 without
          # moving the Rust toolchain or adding Node to the default shell.
          quint = pkgs.mkShellNoCC {
            packages = [
              (import (builtins.fetchTarball {
                url = "https://codeload.github.com/NixOS/nixpkgs/tar.gz/c4761e97a7a1219b83355ea42658cecc5f6d9b40";
                sha256 = "sha256-5MIUMnEVzI7fB5zVYtp7fVQCyDzDlwexov826oEZs/E=";
              }) { inherit system; }).quint
            ];
          };
        }
      );
      checks = eachSystem (system: {
        inherit (self.packages.${system}) aither;
      });
    };
}
