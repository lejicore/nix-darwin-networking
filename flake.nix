# flake.nix
{
  description = "Standalone tester for darwin firewall module";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

  outputs =
    { self, nixpkgs }:
    let
      lib = nixpkgs.lib;
      systems = [
        "aarch64-darwin"
        "x86_64-darwin"
      ];

      # Stub activationScripts so we don't need nix-darwin
      stubActivation =
        { lib, ... }:
        {
          options.system.activationScripts = lib.mkOption {
            type = lib.types.attrsOf (
              lib.types.submodule (_: {
                options.text = lib.mkOption {
                  type = lib.types.lines;
                  default = "";
                };
              })
            );
            default = { };
          };
          config.system.activationScripts = { };
        };

      mkEval =
        system: enable:
        let
          pkgs = import nixpkgs { inherit system; };
        in
        lib.evalModules {
          modules = [
            stubActivation
            ./default.nix
            {
              darwin-networking.firewall = {
                inherit enable;
                #targetFile = "./pf.conf";
                reloadAfter = false;
                allowedTCPPorts = [
                  "22"
                  "443"
                  "3333"
                ];
                allowedTCPPortsRanges = [
                  "1000:1000"
                  "2000:2000"
                  "3000:3000"
                  "4000:4000"
                ];
                allowedUDPPorts = [ "53" ];
                allowedUDPPortsRanges = [ "5000:5000" ];
              };
            }
          ];
          specialArgs = { inherit pkgs lib; };
        };

      scriptText =
        system: enable:
        lib.getAttrFromPath [
          "system"
          "activationScripts"
          "networking"
          "text"
        ] (mkEval system enable).config;

    in
    {
      # -------------------- PACKAGES --------------------
      packages = lib.genAttrs systems (
        system:
        let
          pkgs = import nixpkgs { inherit system; };
        in
        {
          ports-script = pkgs.writeText "ports-activation.sh" (scriptText system true);
          ports-clean = pkgs.writeText "ports-clean.sh" (scriptText system false);
          default = self.packages.${system}.ports-script;
        }
      );

      # ---------------------- APPS ----------------------
      apps = lib.genAttrs systems (
        system:
        let
          pkgs = import nixpkgs { inherit system; };
        in
        {
          apply = {
            type = "app";
            program = toString (pkgs.writeShellScript "apply-ports" (scriptText system true));
          };
          clean = {
            type = "app";
            program = toString (pkgs.writeShellScript "clean-ports" (scriptText system false));
          };
          default = self.apps.${system}.apply;
        }
      );

      # ------------------ DEFAULTS ----------------------
      defaultPackage = lib.genAttrs systems (system: self.packages.${system}.default);
      defaultApp = lib.genAttrs systems (system: self.apps.${system}.default);

      # inside outputs = { self, nixpkgs }: let ... in { ... }
      darwinModules = {
        # consumers can do: imports = [ inputs.<name>.darwinModules.firewall ];
        default = import ./default.nix;
      };
    };
}
