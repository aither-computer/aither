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
        }
      );
      checks = eachSystem (system: {
        inherit (self.packages.${system}) aither;
      });
    };
}
