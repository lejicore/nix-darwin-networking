let
  pkgs  = import <nixpkgs> {};
  lib   = pkgs.lib;
  types = lib.types;

  # Hard stub: declare the exact type AND force a set as the base value.
  stubActivation = { lib, ... }: {
    options.system.activationScripts = lib.mkOption {
      type = types.attrsOf (types.submodule (_: {
        options = {
          text = lib.mkOption {
            type = types.str;     # keep it simple (plain string)
            default = "";
            description = "Shell snippet for this activation step.";
          };
        };
      }));
      default = {};               # default is a set of submodules
      description = "Stub of darwin's activationScripts for testing.";
    };

    # This ensures the base value is a set, so if anything tried to set a bool,
    # our definition wins on the same priority level.
    config.system.activationScripts = {};
  };

  eval = lib.evalModules {
    modules = [
      stubActivation
      ./default.nix
      {
        darwin-networking.firewall = {
          enable = true;  # TRUE -> append; FALSE -> only cleanup
	  targetFile = "pf.conf";
	  reloadAfter = false;
          allowedTCPPorts       = [ "22" "443" "3333" ];
          allowedTCPPortsRanges = [ "1000:1000" "2000:2000" "3000:3000" "4000:4000" ];
          allowedUDPPorts       = [ "53" ];
          allowedUDPPortsRanged = [ "5000:5000" ];
        };
      }
    ];
    specialArgs = { inherit pkgs lib; };
  };
in
lib.getAttrFromPath [ "system" "activationScripts" "ports" "text" ] eval.config
