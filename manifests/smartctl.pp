# @summary smartctl_exporter: SMART health of the host's disks as Prometheus metrics
#
# Installs the upstream smartctl_exporter release (prometheus-community/smartctl_exporter) the same
# way as node_exporter: the release tarball is downloaded, checked against its digest and extracted
# to /opt/smartctl_exporter-<version>.linux-<arch>; /usr/local/bin/smartctl_exporter points at the
# binary in it. No digest, no install.
#
# The exporter runs smartctl, which needs raw access to the disks, so the service runs as root -
# with the filesystem read-only and no new privileges. Only for hosts with physical disks: a
# virtual machine has no SMART.
#
# Independent of the node_exporter class; it serves its own port (9633, the exporter's default).
#
# @param version
#   smartctl_exporter version to install.
# @param checksum
#   Digest of the release asset for this host's architecture. Overrides `checksums`.
# @param checksums
#   Digests keyed by asset filename. The module data carries the ones for `version`.
# @param checksum_type
#   Digest algorithm of `checksum` / `checksums`.
# @param source_url
#   Base URL of the release assets, e.g. a local mirror. Default: the GitHub release of `version`.
# @param listen_address
#   Addresses to listen on, one `--web.listen-address` each. Default: every address.
# @param port
#   Port to listen on.
# @param smartctl_path
#   Path of the smartctl binary.
# @param interval
#   How often the exporter reads the disks (`--smartctl.interval`); a scrape returns the last read.
# @param powermode_check
#   Do not wake a disk in this power mode or lower (`--smartctl.powermode-check`).
# @param devices
#   Disks to read (`--smartctl.device`, e.g. `/dev/sda`). Empty: every disk smartctl finds.
# @param extra_args
#   Further command-line flags, passed as they are.
# @param manage_smartmontools
#   Install the smartmontools package, which provides smartctl.
# @param manage_service
#   Manage smartctl_exporter.service.
#
# @example
#   class { 'node_exporter::smartctl':
#     listen_address => ['192.0.2.10'],
#   }
class node_exporter::smartctl (
  String[1]                                         $version              = '0.15.0',
  Optional[String[1]]                               $checksum             = undef,
  Hash[String[1], String[1]]                        $checksums            = {},
  Enum['sha256', 'sha512']                          $checksum_type        = 'sha256',
  Optional[Stdlib::HTTPUrl]                         $source_url           = undef,
  Optional[Array[Stdlib::IP::Address::Nosubnet, 1]] $listen_address       = undef,
  Stdlib::Port                                      $port                 = 9633,
  Stdlib::Absolutepath                              $smartctl_path        = '/usr/sbin/smartctl',
  Pattern[/\A[0-9]+[smh]\z/]                        $interval             = '60s',
  Enum['never', 'sleep', 'standby', 'idle']         $powermode_check      = 'standby',
  Array[Stdlib::Absolutepath]                       $devices              = [],
  Array[String[1]]                                  $extra_args           = [],
  Boolean                                           $manage_smartmontools = true,
  Boolean                                           $manage_service       = true,
) {
  $arch = $facts['os']['architecture'] ? {
    'aarch64' => 'arm64',
    'arm64'   => 'arm64',
    default   => 'amd64',
  }
  $dirname = "smartctl_exporter-${version}.linux-${arch}"
  $asset   = "${dirname}.tar.gz"
  $binary  = "/opt/${dirname}/smartctl_exporter"
  $base    = pick($source_url, "https://github.com/prometheus-community/smartctl_exporter/releases/download/v${version}")

  # An explicit checksum wins; otherwise the digest must be known for this exact asset.
  if $checksum {
    $asset_checksum = $checksum
  }
  else {
    $asset_checksum = $checksums[$asset]
  }

  unless $asset_checksum {
    $err_what = "node_exporter::smartctl: no ${checksum_type} digest known for ${asset}."
    $err_fix  = 'Add it to node_exporter::smartctl::checksums, or set node_exporter::smartctl::checksum.'
    fail("${err_what} ${err_fix} Refusing to install an unverified binary.")
  }

  if $manage_smartmontools {
    stdlib::ensure_packages(['smartmontools'])
  }

  archive { "/tmp/${asset}":
    ensure          => present,
    source          => "${base}/${asset}",
    extract         => true,
    extract_path    => '/opt',
    creates         => $binary,
    cleanup         => true,
    checksum        => $asset_checksum,
    checksum_type   => $checksum_type,
    checksum_verify => true,
    user            => 'root',
    group           => 'root',
  }

  file { '/usr/local/bin/smartctl_exporter':
    ensure  => link,
    target  => $binary,
    require => Archive["/tmp/${asset}"],
  }

  if $manage_service {
    $listen_args = $listen_address ? {
      undef   => ["--web.listen-address=:${port}"],
      default => $listen_address.map |$ip| {
        if ':' in $ip { "--web.listen-address=[${ip}]:${port}" } else { "--web.listen-address=${ip}:${port}" }
      },
    }

    $args = $listen_args + [
      '--web.telemetry-path=/metrics',
      "--smartctl.path=${smartctl_path}",
      "--smartctl.interval=${interval}",
      "--smartctl.powermode-check=${powermode_check}",
    ] + $devices.map |$d| { "--smartctl.device=${d}" } + $extra_args

    systemd::manage_unit { 'smartctl_exporter.service':
      unit_entry    => {
        'Description'   => 'Prometheus smartctl_exporter',
        'Documentation' => 'https://github.com/prometheus-community/smartctl_exporter',
        'Wants'         => 'network-online.target',
        'After'         => 'network-online.target',
      },
      service_entry => {
        'Type'                 => 'simple',
        # smartctl needs raw access to the disks
        'User'                 => 'root',
        'ExecStart'            => join(['/usr/local/bin/smartctl_exporter'] + $args, ' '),
        'Restart'              => 'on-failure',
        'RestartSec'           => '5',
        'NoNewPrivileges'      => true,
        'ProtectSystem'        => 'strict',
        'ProtectHome'          => true,
        'PrivateTmp'           => true,
        'ProtectControlGroups' => true,
        'ProtectKernelModules' => true,
        'RestrictSUIDSGID'     => true,
        'LockPersonality'      => true,
      },
      install_entry => {
        'WantedBy' => 'multi-user.target',
      },
      enable        => true,
      active        => true,
      subscribe     => File['/usr/local/bin/smartctl_exporter'],
    }
  }
}
