{ config, lib, pkgs, ... }:

with lib;

let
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
