{
  config,
  lib,
  ...
}:

let
  cfg = config.darwin-networking.newFirewall;
  inherit (lib)
    mkIf
    mkMerge
    mkOption
    types
    concatStringsSep
    optionalString
    ;

  # Helper: renders PF rules from declarative lists
  mkRuleLine = proto: ports: ''
    ${optionalString (ports != [ ]) ''
      pass in proto ${proto} from any to any port { ${concatStringsSep ", " ports} }
    ''}
  '';

  # PF accepts ranges "A:B". Let the user provide "A:B" or "A-B".
  normalizeRange =
    s:
    let
      dash = lib.strings.hasInfix "-";
    in
    if dash s then builtins.replaceStrings [ "-" ] [ ":" ] s else s;

  tcpPorts = cfg.allowedTCPPorts;
  tcpRanges = map normalizeRange cfg.allowedTCPPortsRanges;
  udpPorts = cfg.allowedUDPPorts;
  udpRanges = map normalizeRange cfg.allowedUDPPortsRanges;

  # Produces the contents of the anchor file
  anchorText = ''
    # Managed by nix-darwin (${cfg.anchorName})
    # TCP single ports
    ${mkRuleLine "tcp" tcpPorts}

    # TCP ranges
    ${mkRuleLine "tcp" tcpRanges}

    # UDP single ports
    ${mkRuleLine "udp" udpPorts}

    # UDP ranges
    ${mkRuleLine "udp" udpRanges}
  '';
in
{
  options.darwin-networking.newFirewall = {
    enable = mkOption {
      type = types.bool;
      default = false;
      description = "Enable PF anchor management via nix-darwin.";
    };

    anchorName = mkOption {
      type = types.str;
      default = "nix-firewall";
      description = "Anchor name under /etc/pf.anchors/<anchorName>.";
    };

    managePfConf = mkOption {
      type = types.bool;
      default = false;
      description = ''
        If true, append (idempotently) the required lines to /etc/pf.conf:
          anchor "<name>"
          load anchor "<name>" from "/etc/pf.anchors/<name>"
        Leave false if you manage /etc/pf.conf yourself.
      '';
    };
    # When the module is disabled, do we actively clean up what we added?
    purgeOnDisable = mkOption {
      type = types.bool;
      default = true;
      description = ''
        When set, disabling this module removes the anchor file, prunes the two
        anchor lines from /etc/pf.conf (if present), and reloads as needed.
      '';
    };

    # Heavy hammer, off by default: also drop ALL PF states on disable.
    flushStatesOnDisable = mkOption {
      type = types.bool;
      default = false;
      description = ''
        If true, disabling this module also runs `pfctl -F states`, which flushes
        the global PF state table (disruptive: will drop SSH/VPN/etc.).
      '';
    };

    allowedTCPPorts = mkOption {
      type = types.listOf types.str;
      default = [ ];
    };
    allowedTCPPortsRanges = mkOption {
      type = types.listOf types.str;
      default = [ ];
    };
    allowedUDPPorts = mkOption {
      type = types.listOf types.str;
      default = [ ];
    };
    allowedUDPPortsRanges = mkOption {
      type = types.listOf types.str;
      default = [ ];
    };
  };

  # Single config attribute merging enable & disable paths
  config = mkMerge [
    # ---------- Enable path ----------
    (mkIf cfg.enable (mkMerge [
      {
        environment.etc."pf.anchors/${cfg.anchorName}".text = anchorText;
      }
      (mkIf cfg.managePfConf {
        system.activationScripts.preActivation.text = ''
          set -euo pipefail
          pfconf="/etc/pf.conf"
          line1="anchor \"${cfg.anchorName}\""
          line2="load anchor \"${cfg.anchorName}\" from \"/etc/pf.anchors/${cfg.anchorName}\""
          [ -f "$pfconf" ] || echo "# pf.conf created by nix-darwin" > "$pfconf"
          grep -Fqx "$line1" "$pfconf" || echo "$line1" >> "$pfconf"
          grep -Fqx "$line2" "$pfconf" || echo "$line2" >> "$pfconf"
        '';
      })
      {
        system.activationScripts.postActivation.text = ''
          set -euo pipefail
          PFCTL="/sbin/pfctl -q"
          ${optionalString cfg.managePfConf ''
            $PFCTL -f /etc/pf.conf >/dev/null 2>&1 || true
          ''}
          $PFCTL -s info | grep -q "Status: Enabled" || $PFCTL -e >/dev/null 2>&1 || true
          $PFCTL -a "${cfg.anchorName}" -f "/etc/pf.anchors/${cfg.anchorName}" >/dev/null 2>&1 || true
          echo "[pf] anchor '${cfg.anchorName}' loaded."
        '';
      }
    ]))

    # ---------- Disable path ----------
    (mkIf (!cfg.enable && cfg.purgeOnDisable) {
      system.activationScripts.postActivation.text = ''
        set -euo pipefail
        PFCTL="/sbin/pfctl -q"
        name="${cfg.anchorName}"
        pfconf="/etc/pf.conf"
        anchor="/etc/pf.anchors/$name"
        # 1) Flush rules in our anchor (ignore if it doesn't exist)
        $PFCTL -a "$name" -F rules >/dev/null 2>&1 || true
        # 2) Optionally flush ALL PF states (global, disruptive)
        ${optionalString cfg.flushStatesOnDisable ''
          $PFCTL -F states >/dev/null 2>&1 || true
        ''}
        # 3) Remove anchor file if present
        rm -f "$anchor"
        # 4) Prune lines from /etc/pf.conf if present, and reload only if changed
        removed=0
        if [ -f "$pfconf" ]; then
          line1="anchor \"$name\""
          line2="load anchor \"$name\" from \"/etc/pf.anchors/$name\""
          if grep -Fqx "$line1" "$pfconf"; then
            removed=1
          fi
          if grep -Fqx "$line2" "$pfconf"; then
            removed=1
          fi
          tmp="$(mktemp)"
          awk -v n="$name" '
            $0 == "anchor \"" n "\"" { next }
            $0 == "load anchor \"" n "\" from \"/etc/pf.anchors/" n "\"" { next }
            { print }
          ' "$pfconf" > "$tmp" && mv "$tmp" "$pfconf"
        fi
        if [ "$removed" -eq 1 ]; then
          $PFCTL -f "$pfconf" >/dev/null 2>&1 || true
        fi
        echo "[pf] anchor '$name' disabled (rules flushed${optionalString cfg.flushStatesOnDisable ", states flushed"}, file removed)."
      '';
    })
  ];
}
