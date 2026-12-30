{
  description = "OpenTofu modules development environment";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";

  outputs =
    { nixpkgs, ... }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
      tools = with pkgs; [
        git
        jq
        nil
        nixfmt
        opentofu
        shellcheck
        statix
        tflint
        tofu-ls
      ];
      requiredTools = [
        "git"
        "jq"
        "nil"
        "nixfmt"
        "shellcheck"
        "statix"
        "tflint"
        "tofu"
        "tofu-ls"
      ];

      # tofu and op come from the caller's PATH: tofu is the infrastructure repository's own
      # pinned OpenTofu, and op the 1Password CLI wired to the desktop app.
      tofu-local = pkgs.writeShellApplication {
        name = "tofu-local";
        runtimeInputs = with pkgs; [
          coreutils
          curl
          git
          gnused
          gnugrep
          jq
        ];
        text = builtins.readFile ./scripts/tofu-local;
      };

      # ssh and op come from the caller's PATH: ssh is the operator's own, with its keys and
      # known hosts, and op the 1Password CLI wired to the desktop app.
      ci-runner-host = pkgs.writeShellApplication {
        name = "ci-runner-host";
        runtimeInputs = with pkgs; [
          coreutils
          gnutar
          jq
        ];
        runtimeEnv.CI_RUNNER_HOST_FILES = "${./scripts/ci-runner-host.d}";
        text = builtins.readFile ./scripts/ci-runner-host;
      };
    in
    {
      devShells.${system}.default = pkgs.mkShell {
        packages = tools;
      };

      packages.${system} = {
        inherit ci-runner-host tofu-local;
      };

      apps.${system} = {
        ci-runner-host = {
          type = "app";
          program = "${ci-runner-host}/bin/ci-runner-host";
          meta.description = "Install or update a host of ephemeral GitHub Actions runners";
        };

        tofu-local = {
          type = "app";
          program = "${tofu-local}/bin/tofu-local";
          meta.description = "Run tofu plan or apply in a root with credentials from 1Password";
        };
      };

      checks.${system} = {
        # Builds the apps, which runs shellcheck on each script.
        inherit ci-runner-host tofu-local;

        dev-shell-tools =
          pkgs.runCommand "dev-shell-tools"
            {
              nativeBuildInputs = tools;
            }
            ''
              for tool in ${pkgs.lib.escapeShellArgs requiredTools}; do
                command -v "$tool" >/dev/null
              done
              touch "$out"
            '';
      };
    };
}
