{ config, lib, pkgs, ... }:

with lib;

let
  cfg = config.darwin-networking.firewall;

  openDarwinPorts = { isEnabled, tcpPorts, tcpRanges }:
    let
      file = "./pf.conf";
      sed = "${pkgs.gnused}/bin/sed";
      toBashArray = xs:
        "(" + (lib.concatStringsSep " " (map (x: "\"${x}\"") xs)) + ")";
    in ''

     set -euo pipefail
	   ${sed} -i "/# managed by nix-darwin ce493b17c[[:space:]]*$/d" ${file}

     ${if isEnabled then ''
      ports=${toBashArray tcpPorts}
      ranged_ports=${toBashArray tcpRanges}

      for ranged_port in "''${ranged_ports[@]}"; do
        printf '%s\n' "pass in proto tcp from any to any port "''${ranged_port}" # managed by nix-darwin ce493b17c" >> ${file}
      done

      for port in "''${ports[@]}"; do
        printf '%s\n' "pass in proto tcp from any to any port "''${port}" # managed by nix-darwin ce493b17c" >> ${file}
      done
    '' else '' : ''}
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
    system.activationScripts.ports.text = ''
      # Ports settings
      echo >&2 "setting up ports..."
      ${openDarwinPorts { isEnabled = cfg.enable; tcpPorts = cfg.allowedTCPPorts; tcpRanges = cfg.allowedTCPPortsRanges; }}

    '';
  };
}
