{
  lib,
  rustPlatform,
  makeWrapper,
  python3,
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
  nativeBuildInputs = [ makeWrapper ];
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
