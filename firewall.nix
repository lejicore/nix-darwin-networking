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

  config = mkIf cfg.enable (mkMerge [

    {
      environment.etc."pf.anchors/${cfg.anchorName}".text = anchorText;
    }

    # 2) Optionally, insert the two anchor lines into /etc/pf.conf (idempotent)
    (mkIf cfg.managePfConf {
      system.activationScripts.preActivation.text = ''
        set -euo pipefail
        name="${cfg.anchorName}"
        pfconf="/etc/pf.conf"
        line1="anchor \"${cfg.anchorName}\""
        line2="load anchor \"${cfg.anchorName}\" from \"/etc/pf.anchors/${cfg.anchorName}\""

        # Crée pf.conf si absent
        if [ ! -f "$pfconf" ]; then
          echo "# pf.conf created by nix-darwin" > "$pfconf"
        fi

        # Ajouts idempotents
        grep -Fqx "$line1" "$pfconf" || echo "$line1" >> "$pfconf"
        grep -Fqx "$line2" "$pfconf" || echo "$line2" >> "$pfconf"
      '';
    })

    # 3) Properly reload PF after deposit/update (nix-darwin only supports `.text`)
    {
      system.activationScripts.postActivation.text = ''
        set -euo pipefail
        # Reload the main ruleset only if we manage /etc/pf.conf
        ${optionalString cfg.managePfConf ''
          /sbin/pfctl -f /etc/pf.conf >/dev/null 2>&1 || true
        ''}
        # Enable PF if disabled
        /sbin/pfctl -s info | grep -q "Status: Enabled" || /sbin/pfctl -e >/dev/null 2>&1 || true
        # (Re)load our anchor (safe even if already referenced in pf.conf)
        /sbin/pfctl -a "${cfg.anchorName}" -f "/etc/pf.anchors/${cfg.anchorName}" >/dev/null 2>&1 || true
        echo "[pf] anchor '${cfg.anchorName}' loaded."
      '';
    }

  ]);
}
