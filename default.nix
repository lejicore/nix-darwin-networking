{ config, lib, pkgs, ... }:

with lib;

let
  cfg = config.darwin-networking.firewall;

  # thread target file from options; default /etc/pf.conf
  targetFile = cfg.targetFile;

  openDarwinPorts = { isEnabled, tcpPorts, tcpRanges, udpPorts, udpRanges }:
    let
      file = targetFile;
      #file = "${toString ./.}/pf.conf";   # anchor to repo dir (no CWD surprises)
      sed = "${pkgs.gnused}/bin/sed";
      toBashArray = xs:
        "(" + (lib.concatStringsSep " " (map (x: "\"${x}\"") xs)) + ")";
    in ''

     #set -euo pipefail

     # Ensure the file exists so sed -i won't abort the whole script
     if [ ! -f "${file}" ]; then
        : > "${file}"
     fi

	   ${sed} -i "/# managed by nix-darwin ce493b17c[[:space:]]*$/d" ${file}

     ${if isEnabled then ''
      tcpPorts=${toBashArray tcpPorts}
      tcpRanges=${toBashArray tcpRanges}
      udpPorts=${toBashArray udpPorts}
      udpRanges=${toBashArray udpRanges}

      for tcpRange in "''${tcpRanges[@]}"; do
        printf '%s\n' "pass in proto tcp from any to any port ''${tcpRange} # managed by nix-darwin ce493b17c" >> "${file}"
      done

      for tcpPort in "''${tcpPorts[@]}"; do
        printf '%s\n' "pass in proto tcp from any to any port ''${tcpPort} # managed by nix-darwin ce493b17c" >> "${file}"
      done

      for udpRange in "''${udpRanges[@]}"; do
        printf '%s\n' "pass in proto udp from any to any port ''${udpRange} # managed by nix-darwin ce493b17c" >> "${file}"
      done

      for udpPort in "''${udpPorts[@]}"; do
        printf '%s\n' "pass in proto udp from any to any port ''${udpPort} # managed by nix-darwin ce493b17c" >> "${file}"
      done
    '' else '' : ''}

    ${lib.optionalString cfg.reloadAfter ''
    # reload pf rules after mutation (enable if necessary)
    /sbin/pfctl -f ${file} || /usr/sbin/pfctl -f ${file} || true
    ''}

   cat ${file}
  '';
in

{

  options = {
    darwin-networking.firewall = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Enable or disable the firewall.
        '';
      };

    targetFile = mkOption {
        type = types.str;         # could be types.path; str is flexible for tests
        default = "/Users/Nebj/test/darwin-networking/pf.conf"; # good default for nix-darwin
        description = "pf.conf file to mutate.";
      };

    reloadAfter = mkOption {
        type = types.bool;
        default = true;
        description = "Reload pf rules after editing targetFile.";
      };

      allowedTCPPorts = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        description = ''
          A list of allowed TCP ports.
        '';
      };

      allowedTCPPortsRanges = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        description = ''
          A list of allowed TCP port ranges (e.g., "8000-8100").
        '';
      };

      allowedUDPPorts = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        description = ''
          A list of allowed UDP ports.
        '';
      };

      allowedUDPPortsRanged = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        description = ''
          A list of allowed UDP port ranges (e.g., "5000-5100").
        '';
      };
    };
  };

  config = {
  system.activationScripts."darwin-networking-firewall".text = ''
    # Debug info (always runs)
    echo "SCRIPT: darwinNetworkingPorts starting $(date)" >> /var/tmp/darwinNetworkingPorts.ran
    echo "SCRIPT: enable=${toString cfg.enable}" >> /var/tmp/darwinNetworkingPorts.ran
    echo "SCRIPT: targetFile=${cfg.targetFile}" >> /var/tmp/darwinNetworkingPorts.ran
    
    # The actual script (content depends on enable state)
    ${openDarwinPorts { 
      isEnabled = cfg.enable;  # This handles enable/disable logic internally
      tcpPorts = cfg.allowedTCPPorts;
      tcpRanges = cfg.allowedTCPPortsRanges;
      udpPorts = cfg.allowedUDPPorts;
      udpRanges = cfg.allowedUDPPortsRanged;
    }}
    
    echo "SCRIPT: darwinNetworkingPorts done $(date)" >> /var/tmp/darwinNetworkingPorts.ran
  '';
};
}
