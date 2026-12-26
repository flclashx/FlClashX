{
  self,
}:
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.services.flclashx;

  # The Helper refuses to run for nobody, so the account that may drive the Core
  # is explicit rather than inferred from whoever runs the installer.
  owner = config.users.users.${cfg.user};

  # An unset `group` means NixOS gives the account a group of its own name, so
  # the empty default is not a group name systemd would accept.
  ownerGroup = if owner.group == "" then cfg.user else owner.group;

  # The Helper parses both as unsigned integers and rejects 0, so they cannot be
  # left unset. NixOS only pins a UID at build time if the account names one --
  # otherwise activation picks a free ID and records it in the passwd database,
  # which is the only place the number exists. Resolve it when the unit starts.
  launch = pkgs.writeShellScript "flclashx-helper" ''
    FLCLASH_HELPER_OWNER_UID=$(${lib.getExe' pkgs.coreutils "id"} -u ${lib.escapeShellArg cfg.user})
    FLCLASH_HELPER_OWNER_GID=$(${lib.getExe' pkgs.coreutils "id"} -g ${lib.escapeShellArg cfg.user})
    export FLCLASH_HELPER_OWNER_UID FLCLASH_HELPER_OWNER_GID
    exec ${lib.escapeShellArg "${cfg.package}/app/flclashx/FlClashXHelperService"}
  '';
in
{
  options.services.flclashx = {
    enable = lib.mkEnableOption "the FlClashX Helper, which runs the FlClash Core as root";

    package = lib.mkOption {
      type = lib.types.package;
      default = self.packages.${pkgs.stdenv.hostPlatform.system}.default;
      defaultText = lib.literalExpression "self.packages.\${pkgs.stdenv.hostPlatform.system}.default";
      description = "The FlClashX build whose Helper runs.";
    };

    user = lib.mkOption {
      type = lib.types.str;
      example = "alice";
      description = ''
        The account allowed to drive the Helper, and whose TUN traffic the Core
        carries. The Helper socket is a `0660` Unix socket that root owns with
        this account's primary group, and it drops connections from any other
        UID.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = config.users.users ? ${cfg.user};
        message = "services.flclashx.user names ${cfg.user}, which no users.users entry defines.";
      }
    ];

    systemd.services.flclashx-helper = {
      description = "FlClashX Helper starts the FlClash Core with the privileges TUN mode needs.";

      # Mirrors the unit the Helper writes into /etc/systemd/system on other
      # distributions, where the app installs it itself.
      after = [
        "network-online.target"
        "nftables.service"
        "iptables.service"
      ];
      wants = [ "network-online.target" ];
      startLimitIntervalSec = 60;
      startLimitBurst = 5;

      wantedBy = [ "multi-user.target" ];

      # The Core shells out to iptables and nft to redirect traffic, and NixOS
      # puts neither on systemd's default PATH.
      path = with pkgs; [
        iproute2
        iptables
        nftables
      ];

      serviceConfig = {
        Type = "simple";
        ExecStart = launch;
        Group = ownerGroup;
        Restart = "on-failure";
        RestartSec = 5;

        # The Helper binds $RUNTIME_DIRECTORY/helper.sock, and the app looks for
        # it at /run/flclashx/helper.sock.
        RuntimeDirectory = "flclashx";
        RuntimeDirectoryMode = "0755";
      };
    };
  };
}
