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
                managePfConf = true;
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

      # store file with the exact anchor content for this system
      anchorStoreFile =
        system:
        (import nixpkgs { inherit system; }).writeText "pf-anchor-${newAnchorName system}.conf" (
          newAnchorText system
        );
    in
    {
      # -------------------- PACKAGES --------------------
      packages = lib.genAttrs systems (
        system:
        let
          pkgs = import nixpkgs { inherit system; };
        in
        {
          ports-script = (pkgs.writeText "ports-activation.sh" (scriptTextOld system true)).overrideAttrs (_: {
            meta = { description = "Legacy activation script to manage pf.conf rules"; };
          });
          ports-clean = (pkgs.writeText "ports-clean.sh" (scriptTextOld system false)).overrideAttrs (_: {
            meta = { description = "Legacy cleanup script to remove pf.conf rules"; };
          });

          ports-script1 = (pkgs.writeText "ports-activation1.sh" (scriptTextNew system true)).overrideAttrs (_: {
            meta = { description = "New module activation script (anchor-based)"; };
          });
          ports-clean2 = (pkgs.writeText "ports-clean1.sh" (scriptTextNew system false)).overrideAttrs (_: {
            meta = { description = "New module cleanup script (anchor-based)"; };
          });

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
            meta = {
              description = "Apply legacy pf.conf port rules (non-anchor)";
            };
          };
          clean = {
            type = "app";
            program = toString (pkgs.writeShellScript "clean-ports" (scriptTextOld system false));
            meta = {
              description = "Clean legacy pf.conf port rules (non-anchor)";
            };
          };
          newApply = {
            type = "app";
            program = toString (
              pkgs.writeShellScript "apply-ports1" ''
                set -euo pipefail
                # Self-elevate so you can run "nix run .#newApply" without sudo
                if [ "$EUID" -ne 0 ]; then exec sudo -H -- "$0" "$@"; fi

                name='${newAnchorName system}'
                anchor_dst="/etc/pf.anchors/$name"
                anchor_src='${anchorStoreFile system}'
                pfconf="/etc/pf.conf"
                PFCTL="/sbin/pfctl -q"

                # Ensure anchors dir exists, then install file atomically
                install -d -m 0755 /etc/pf.anchors
                install -m 0644 "$anchor_src" "$anchor_dst"

                # Optionally ensure pf.conf references the anchor (idempotent)
                if ${if newManagePfConf system then "true" else "false"}; then
                  line1="anchor \"$name\""
                  line2="load anchor \"$name\" from \"/etc/pf.anchors/$name\""
                  [ -f "$pfconf" ] || echo "# pf.conf created by darwin-networking test harness" > "$pfconf"
                  added=0
                  grep -Fqx "$line1" "$pfconf" || { echo "$line1" >> "$pfconf"; added=1; }
                  grep -Fqx "$line2" "$pfconf" || { echo "$line2" >> "$pfconf"; added=1; }
                  # Only reload main ruleset if we actually modified pf.conf
                  if [ "$added" -eq 1 ]; then $PFCTL -f "$pfconf" >/dev/null 2>&1 || true; fi
                fi

                # Reload global config, enable PF if needed, load the anchor
                $PFCTL -s info | grep -q "Status: Enabled" || $PFCTL -e >/dev/null 2>&1 || true
                $PFCTL -a "$name" -f "$anchor_dst" >/dev/null 2>&1 || true

                echo "[pf] anchor '$name' written and loaded from $anchor_dst."
              ''
            );
            meta = {
              description = "Install and load PF anchor from Nix store";
            };
          };
          newClean = {
            type = "app";
            program = toString (
              pkgs.writeShellScript "clean-ports1" ''
                set -euo pipefail
                # Self-elevate so you can run "nix run .#newClean" without sudo
                if [ "$EUID" -ne 0 ]; then exec sudo -H -- "$0" "$@"; fi

                name='${newAnchorName system}'
                pfconf="/etc/pf.conf"
                anchor_dst="/etc/pf.anchors/$name"
                PFCTL="/sbin/pfctl -q"

                # Flush the anchor rules (ignore if missing)
                $PFCTL -a "$name" -F rules >/dev/null 2>&1 || true

                # Remove anchor file
                rm -f "$anchor_dst"

                # Optionally strip lines from pf.conf and reload
                if ${if newManagePfConf system then "true" else "false"}; then
                  line1="anchor \"$name\""
                  line2="load anchor \"$name\" from \"/etc/pf.anchors/$name\""
                  removed=0
                  if [ -f "$pfconf" ]; then
                    # Detect if either line is present so we only reload when needed
                    grep -Fqx "$line1" "$pfconf" && removed=1 || true
                    grep -Fqx "$line2" "$pfconf" && removed=1 || true
                    if [ -f "$pfconf" ]; then
                      tmp="$(mktemp)"
                      awk -v n="$name" '
                      $0 == "anchor \"" n "\"" { next }
                      $0 == "load anchor \"" n "\" from \"/etc/pf.anchors/" n "\"" { next }
                      { print }
                      ' "$pfconf" > "$tmp" && mv "$tmp" "$pfconf"
                    fi
                  fi
                  if [ "$removed" -eq 1 ]; then $PFCTL -f "$pfconf" >/dev/null 2>&1 || true; fi
                fi

                echo "[pf] anchor '$name' cleaned (file removed, rules flushed)."
              ''
            );
            meta = {
              description = "Flush anchor rules and remove PF anchor file";
            };
          };
          # Hard cleaner: ALSO flushes the global PF state table (disruptive).
          newCleanHard = {
            type = "app";
            program = toString (
              pkgs.writeShellScript "clean-ports1-hard" ''
                set -euo pipefail
                # Self-elevate so you can run "nix run .#newCleanHard" without sudo
                if [ "$EUID" -ne 0 ]; then exec sudo -H -- "$0" "$@"; fi

                name='${newAnchorName system}'
                pfconf="/etc/pf.conf"
                anchor_dst="/etc/pf.anchors/$name"
                PFCTL="/sbin/pfctl -q"

                # Flush the anchor rules (ignore if missing)
                $PFCTL -a "$name" -F rules >/dev/null 2>&1 || true
                # HARD CUTOVER: flush ALL states (global, will drop SSH/VPN/etc.)
                $PFCTL -F states >/dev/null 2>&1 || true

                # Remove anchor file
                rm -f "$anchor_dst"

                # Optionally strip lines from pf.conf and reload
                if ${if newManagePfConf system then "true" else "false"}; then
                  line1="anchor \"$name\""
                  line2="load anchor \"$name\" from \"/etc/pf.anchors/$name\""
                  removed=0
                  if [ -f "$pfconf" ]; then
                    grep -Fqx "$line1" "$pfconf" && removed=1 || true
                    grep -Fqx "$line2" "$pfconf" && removed=1 || true
                    tmp="$(mktemp)"
                    awk -v n="$name" '
                      $0 == "anchor \"" n "\"" { next }
                      $0 == "load anchor \"" n "\" from \"/etc/pf.anchors/" n "\"" { next }
                      { print }
                    ' "$pfconf" > "$tmp" && mv "$tmp" "$pfconf"
                  fi
                  if [ "$removed" -eq 1 ]; then $PFCTL -f "$pfconf" >/dev/null 2>&1 || true; fi
                fi

                echo "[pf] anchor '$name' HARD cleaned (rules+states flushed, file removed)."
              ''
            );
            meta = {
              description = "Hard clean: also flush global PF state table (disruptive)";
            };
          };

          default = self.apps.${system}.apply;
        }
      );

      # ---------------------- CHECKS --------------------
      # Run with: nix flake check
      checks = lib.genAttrs systems (system: {
        # Evaluate new module and materialize its anchor text
        eval-newFirewall = (anchorStoreFile system).overrideAttrs (_: {
          meta = { description = "Check: newFirewall anchor text materializes"; };
        });
        # Evaluate legacy module by building its activation script
        eval-oldFirewall = self.packages.${system}.ports-script.overrideAttrs (_: {
          meta = { description = "Check: legacy activation script builds"; };
        });
      });

      # nix-darwin consumers can import either or both
      darwinModules = {
        oldFirewall = oldModule;
        newFirewall = newModule;
        # keep "default" if you want backward-compat
        default = oldModule;
      };
    };
}
