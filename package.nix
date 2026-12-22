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
      ./examples/cached.rs
      ./examples/iris.rs
    ];
  };
  cargoLock.lockFile = ./Cargo.lock;
  cargoBuildFlags = [
    "-p"
    "aither"
  ];
  nativeBuildInputs = [
    makeWrapper
    pkg-config
  ];
  # Parquet files use zstd. The build links the library from nixpkgs.
  buildInputs = [ zstd ];
  # CI runs the tests with Cargo. Here they would compile DataFusion a second
  # time, so check what only this build can break: the installed program.
  doCheck = false;
  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    iris=$out/share/aither/examples/iris.csv
    runs=$(mktemp -d)
    "$out/bin/aither" run "$iris" --runs "$runs" | grep -F '"accuracy":1.0'
    "$out/bin/aither" verify "$iris" --runs "$runs" | grep -F '"outcome":"identical"'
    echo '5.1,3.5,1.4,0.2' | "$out/bin/aither" predict --runs "$runs" | grep -F Iris-setosa
    "$out/bin/aither" sql 'SELECT count(*) AS n FROM iris' "$iris" --format csv | grep -Fx 150
    runHook postInstallCheck
  '';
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
