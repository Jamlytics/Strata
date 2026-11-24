 {
  description = "Nix environment for Strata";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
  };

  outputs = { self, nixpkgs, ... }:
    let
      system = "x86_64-linux";
      pkgs = import nixpkgs {
        inherit system;
        # Allow NVIDIA's CUDA toolkit (nvcc, cudart, cuBLAS, ...).
        config.allowUnfree = true;
        config.cudaSupport = true;
      };

      # setup.py wants CUDA 13.0: the ready-made engine is built with 13.0.88, and 13.2.0/13.2.1 miscompile for sm_120.
      cudaPackages = pkgs.cudaPackages_13_0;
      # One merged toolkit root (bin/nvcc, include/, lib/ with cudart and cuBLAS) for CUDA_HOME / CUDAToolkit_ROOT.
      cuda = cudaPackages.cudatoolkit;
      # The gcc that this nvcc supports as its host compiler.
      stdenv = cudaPackages.backendStdenv;
    in
    {
      devShells = let
        clientShells = {
          pi = pkgs.mkShell {
            packages = with pkgs; [
              pi-coding-agent
              nodejs
            ];
            shellHook = ''
              pi install npm:pi-strata
              pi install npm:pi-local-token-costs
              #pi install npm:pi-ssh-remote
              pi install npm:pi-web-access
              pi install npm:pi-better-edit
              pi install npm:pi-token-speed
              pi install npm:@observal/pi-insights
            '';
          };
          cline = pkgs.mkShell {
            packages = let
              # VykosMolt/cline 84e0e95, branch fix/nixos-shell-13722 (51 commits past v4.1.26).
              clineFixed = pkgs.cline.overrideAttrs (final: prev: {
                version = "3.0.74";
                src = pkgs.fetchFromGitHub {
                  owner = "VykosMolt";
                  repo = "cline";
                  rev = "84e0e95611131bdddc1cc4f67f0ca67bc05bbe6b";
                  hash = "sha256-SqYY04HfANwPI2d5ZK9OPgCbz3gxD6Hgvk2PNuzNI/s=";
                };
                node_modules = prev.node_modules.overrideAttrs (f: p: {
                  inherit (final) version src;
                  outputHash = "sha256-hbyiZkehz1S0oitTulJpx/b6Al+FmL2KZgVa+v8cWCQ=";
                });
              });
            in [
              clineFixed
              pkgs.bash
            ];
          };
        };
       in {
        ${system} = {
          default = (pkgs.mkShell.override { inherit stdenv; }) {
            packages = with pkgs; [
              # ./setup.sh: makes .venv and runs setup.py
              python3

              # setup.py's engine build. cmake/ninja from PATH: the pip wheels' binaries do not run on NixOS.
              cuda
              cmake
              ninja
            ];

            shellHook = ''
              export CUDA_HOME=${cuda}
              export CUDA_PATH=${cuda}
              export CUDAHOSTCXX=${stdenv.cc}/bin/c++
              # The pip wheels in .venv (numpy, pillow, ...) need libstdc++ and zlib; the engine needs the driver's libcuda.
              export LD_LIBRARY_PATH=/run/opengl-driver/lib:${pkgs.lib.makeLibraryPath [ stdenv.cc.cc.lib pkgs.zlib ]}''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}
            '';
          };

          python = (pkgs.mkShell.override { inherit stdenv; }) {
            packages = [
              (pkgs.python3.withPackages (python-pkgs: with python-pkgs; [
                jinja2
                regex
              ]))
            ];
          };
        } // clientShells;
      };
    };
}
