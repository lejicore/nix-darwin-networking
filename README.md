## nix-darwin-networking

Declarative PF firewall helpers for `nix-darwin`.

The primary module manages a PF anchor under `/etc/pf.anchors/<anchorName>` and can optionally ensure `/etc/pf.conf` loads that anchor. A legacy module is still available for direct `pf.conf` mutation, but the anchor-based module is the intended interface.

### Features

- Configure allowed TCP and UDP ports declaratively from `nix-darwin`
- Manage a dedicated PF anchor instead of mutating the whole ruleset
- Optionally add the required anchor lines to `/etc/pf.conf`
- Provide flake apps for apply/clean testing outside a full `darwin-rebuild`
- Keep legacy direct-`pf.conf` behavior available for comparison and migration

### Quick Start

Import the primary module from your flake and configure `darwin-networking.firewall`.

```nix
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    nix-darwin.url = "github:LnL7/nix-darwin";
    darwin-networking.url = "github:lejicore/nix-darwin-networking";
  };

  outputs = inputs@{ self, nixpkgs, nix-darwin, darwin-networking, ... }: {
    darwinConfigurations.my-mac = nix-darwin.lib.darwinSystem {
      system = "aarch64-darwin";
      modules = [
        darwin-networking.darwinModules.firewall
        {
          darwin-networking.firewall = {
            enable = true;
            managePfConf = true;
            allowedTCPPorts = [ "22" "80" "443" ];
            allowedUDPPorts = [ "53" ];
          };
        }
      ];
    };
  };
}
```

Apply it with:

```sh
darwin-rebuild switch --flake .#my-mac
```

Verify the loaded rules:

```sh
sudo pfctl -a nix-firewall -sr
```

### Configuration Examples

Minimal example:

```nix
{
  darwin-networking.firewall = {
    enable = true;
    allowedTCPPorts = [ "22" "443" ];
  };
}
```

Manage `/etc/pf.conf` automatically:

```nix
{
  darwin-networking.firewall = {
    enable = true;
    anchorName = "nix-firewall";
    managePfConf = true;
    allowedTCPPorts = [ "22" "443" "3333" ];
    allowedTCPPortsRanges = [ "8000:8100" ];
    allowedUDPPorts = [ "53" ];
    allowedUDPPortsRanges = [ "6000:6010" ];
  };
}
```

If you already manage `/etc/pf.conf` yourself:

```nix
{
  darwin-networking.firewall = {
    enable = true;
    managePfConf = false;
    anchorName = "custom-anchor";
    allowedTCPPorts = [ "443" ];
  };
}
```

In that case, ensure your `pf.conf` contains lines like:

```pf
anchor "custom-anchor"
load anchor "custom-anchor" from "/etc/pf.anchors/custom-anchor"
```

Disable cleanup behavior only if you want anchor state to remain when the module is turned off:

```nix
{
  darwin-networking.firewall = {
    enable = false;
    purgeOnDisable = false;
  };
}
```

### Flake Apps

For local testing without a full `darwin-rebuild`:

- `nix run .#firewallApply`: write and load the anchor
- `nix run .#firewallClean`: flush anchor rules and remove the anchor file
- `nix run .#firewallCleanHard`: also flush the global PF state table
- `nix run .#apply`: legacy direct-`pf.conf` apply path
- `nix run .#clean`: legacy direct-`pf.conf` cleanup path

Compatibility aliases are still present for `newApply`, `newClean`, and `newCleanHard`.

### Module Exports

- `darwinModules.firewall`: primary anchor-based module
- `darwinModules.legacyFirewall`: legacy direct-`pf.conf` module
- `darwinModules.default`: currently points to `darwinModules.firewall`

Compatibility aliases are also exported for `darwinModules.newFirewall` and `darwinModules.oldFirewall`.

### Options

Primary options under `darwin-networking.firewall`:

- `enable`
- `anchorName`
- `managePfConf`
- `purgeOnDisable`
- `flushStatesOnDisable`
- `allowedTCPPorts`
- `allowedTCPPortsRanges`
- `allowedUDPPorts`
- `allowedUDPPortsRanges`

Port ranges may be written as `"8000:8100"` or `"8000-8100"`.

### Legacy Module

The legacy module in `default.nix` mutates a target `pf.conf` directly. It remains available for testing and migration, but the anchor-based module is the preferred interface for nix-darwin use.

### Safety Notes

- PF changes require root.
- `firewallCleanHard` and `flushStatesOnDisable = true` are disruptive and can drop active SSH, VPN, or other stateful connections.
- If `managePfConf = false`, loading the anchor is your responsibility.

### Development

Run evaluation checks with:

```sh
nix flake check
```
