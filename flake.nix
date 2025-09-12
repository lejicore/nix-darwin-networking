# flake.nix
{
  description = "Firewall manager for nix-darwin";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

  outputs =
    { self, nixpkgs }:
    let
      lib = nixpkgs.lib;
      systems = [
        "aarch64-darwin"
        "x86_64-darwin"
      ];
      # expose modules
      oldModule = import ./default.nix;
      newModule = import ./firewall.nix;

      # Stub activationScripts so we don't need nix-darwin
      stubActivation =
        { lib, ... }:
        {
          options.system.activationScripts = lib.mkOption {
            # Allow both "networking" and "postActivation" with the fields we use.
            type = lib.types.attrsOf (
              lib.types.submodule (_: {
                options = {
                  text = lib.mkOption {
                    type = lib.types.lines;
                    default = "";
                  };
                  supportsDryActivation = lib.mkOption {
                    type = lib.types.bool;
                    default = true;
                  };
                };
              })
            );
            default = { };
          };
          config.system.activationScripts = { };

          # ---- add a minimal stub for environment.etc ----
          options.environment.etc = lib.mkOption {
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
          config.environment.etc = { };

        };

      mkEval =
        system:
        {
          enableOld ? true,
          enableNew ? false,
        }:
        let
          pkgs = import nixpkgs { inherit system; };
        in
        lib.evalModules {
          modules = [
            stubActivation
            oldModule
            newModule
            {
              darwin-networking.firewall = {
                enable = enableOld;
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
            {
              darwin-networking.newFirewall = {
                enable = enableNew;
                managePfConf = false;
                anchorName = "nix-firewall";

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

      # Safely read activation script texts (default = "")
      scriptTextOld =
        system: enableOld:
        lib.attrByPath
          [
            "system"
            "activationScripts"
            "networking"
            "text"
          ]
          ""
          (mkEval system {
            inherit enableOld;
            enableNew = false;
          }).config;

      scriptTextNew =
        system: enableNew:
        lib.attrByPath
          [
            "system"
            "activationScripts"
            "postActivation"
            "text"
          ]
          ""
          (mkEval system {
            enableOld = false;
            inherit enableNew;
          }).config;

      # -------- values we need to self-materialize the anchor for nix run --------
      newAnchorName =
        system:
        lib.attrByPath [ "darwin-networking" "newFirewall" "anchorName" ] "nix-firewall"
          (mkEval system {
            enableOld = false;
            enableNew = true;
          }).config;

      newAnchorText =
        system:
        let
          name = newAnchorName system;
        in
        lib.attrByPath [ "environment" "etc" "pf.anchors/${name}" "text" ] ""
          (mkEval system {
            enableOld = false;
            enableNew = true;
          }).config;

      newManagePfConf =
        system:
        lib.attrByPath [ "darwin-networking" "newFirewall" "managePfConf" ] false
          (mkEval system {
            enableOld = false;
            enableNew = true;
          }).config;
    in
    {
      # -------------------- PACKAGES --------------------
      packages = lib.genAttrs systems (
        system:
        let
          pkgs = import nixpkgs { inherit system; };
        in
        {
          ports-script = pkgs.writeText "ports-activation.sh" (scriptTextOld system true);
          ports-clean = pkgs.writeText "ports-clean.sh" (scriptTextOld system false);

          ports-script1 = pkgs.writeText "ports-activation1.sh" (scriptTextNew system true);
          ports-clean2 = pkgs.writeText "ports-clean1.sh" (scriptTextNew system false);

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
            program = toString (pkgs.writeShellScript "apply-ports" (scriptTextOld system true));
          };
          clean = {
            type = "app";
            program = toString (pkgs.writeShellScript "clean-ports" (scriptTextOld system false));
          };
          newApply = {
            type = "app";
            program = toString (
              pkgs.writeShellScript "apply-ports1" ''
                                              set -euo pipefail
                                              if [ "$EUID" -ne 0 ]; then
                                                echo "Please run as root (e.g., sudo nix run .#newApply)" >&2
                                                exit 1
                                              fi
                                              name='${newAnchorName system}'
                                              mkdir -p /etc/pf.anchors
                                              # write anchor file exactly as the module would produce it
                                              cat > "/etc/pf.anchors/$name" <<'EOF'
                                	      ${newAnchorText system}
EOF

                                              if ${if newManagePfConf system then "true" else "false"}; then
                                                pfconf="/etc/pf.conf"
                                                line1="anchor \"$name\""
                                                line2="load anchor \"$name\" from \"/etc/pf.anchors/$name\""
                                                [ -f "$pfconf" ] || echo "# pf.conf created by darwin-networking test harness" > "$pfconf"
                                                grep -Fqx "$line1" "$pfconf" || echo "$line1" >> "$pfconf"
                                                grep -Fqx "$line2" "$pfconf" || echo "$line2" >> "$pfconf"
                                              fi

                                              # reload and enable PF, then load the anchor
                                              /sbin/pfctl -f /etc/pf.conf >/dev/null 2>&1 || true
                                              /sbin/pfctl -s info | grep -q "Status: Enabled" || /sbin/pfctl -e
                                              /sbin/pfctl -a "$name" -f "/etc/pf.anchors/$name"
                                              echo "[pf] anchor '$name' written and loaded."
              ''
            );
          };
          newClean = {
            type = "app";
            program = toString (
              pkgs.writeShellScript "clean-ports1" ''
                set -euo pipefail
                if [ "$EUID" -ne 0 ]; then
                  echo "Please run as root (e.g., sudo nix run .#newClean)" >&2
                  exit 1
                fi
                name='${newAnchorName system}'
                # flush anchor rules, ignore if absent
                /sbin/pfctl -a "$name" -F rules >/dev/null 2>&1 || true
                # remove anchor file
                rm -f "/etc/pf.anchors/$name"
                if ${if newManagePfConf system then "true" else "false"}; then
                  pfconf="/etc/pf.conf"
                  if [ -f "$pfconf" ]; then
                    tmp="$(mktemp)"
                    awk -v n="$name" '
                      $0 == "anchor \"" n "\"" { next }
                      $0 == "load anchor \"" n "\" from \"/etc/pf.anchors/" n "\"" { next }
                      { print }
                    ' "$pfconf" > "$tmp" && mv "$tmp" "$pfconf"
                  fi
                  /sbin/pfctl -f /etc/pf.conf >/dev/null 2>&1 || true
                fi
                echo "[pf] anchor '$name' cleaned."
              ''
            );
          };
          default = self.apps.${system}.apply;
        }
      );

      # ------------------ DEFAULTS ----------------------
      defaultPackage = lib.genAttrs systems (system: self.packages.${system}.default);
      defaultApp = lib.genAttrs systems (system: self.apps.${system}.default);

      # nix-darwin consumers can import either or both
      darwinModules = {
        oldFirewall = oldModule;
        newFirewall = newModule;
        # keep "default" if you want backward-compat
        default = oldModule;
      };
    };
}
