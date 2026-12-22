{
  lib,
  rustPlatform,
  makeWrapper,
  pkg-config,
  python3,
  zstd,
}:

rustPlatform.buildRustPackage {
  pname = "aither";
  version = (builtins.fromTOML (builtins.readFile ./Cargo.toml)).workspace.package.version;
  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./Cargo.toml
      ./Cargo.lock
      ./LICENSE
      ./NOTICE
      ./crates
      ./examples/iris.csv
      ./examples/iris.py
      ./examples/iris.rs
    ];
  };
  cargoLock.lockFile = ./Cargo.lock;
  cargoBuildFlags = [
    "-p"
    "aither"
  ];
  cargoTestFlags = [
    "-p"
    "aither"
  ];
  nativeBuildInputs = [
    makeWrapper
    pkg-config
  ];
  # Parquet files use zstd. The build links the library from nixpkgs.
  buildInputs = [ zstd ];
  nativeCheckInputs = [ python3 ];
  postInstall = ''
    install -Dm644 -t "$out/share/aither/examples" examples/iris.csv examples/iris.py
    install -Dm644 -t "$out/share/doc/aither" LICENSE NOTICE
    wrapProgram "$out/bin/aither" --prefix PATH : "$out/bin:${lib.makeBinPath [ python3 ]}"
  '';
  meta = {
    description = "Train, record and serve machine learning models locally";
    mainProgram = "aither";
    license = lib.licenses.asl20;
  };
}
