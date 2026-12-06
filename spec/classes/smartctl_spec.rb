# frozen_string_literal: true

require 'spec_helper'

describe 'node_exporter::smartctl' do
  on_supported_os.each do |os, os_facts|
    context "on #{os}" do
      let(:facts) { os_facts }
      let(:asset) { 'smartctl_exporter-0.15.0.linux-amd64.tar.gz' }
      let(:binary) { '/opt/smartctl_exporter-0.15.0.linux-amd64/smartctl_exporter' }

      context 'with default parameters' do
        it { is_expected.to compile.with_all_deps }
        it { is_expected.to contain_package('smartmontools') }

        # The digest comes from the module's own data and is always verified.
        it {
          is_expected.to contain_archive("/tmp/#{asset}")
            .with(
              source: "https://github.com/prometheus-community/smartctl_exporter/releases/download/v0.15.0/#{asset}",
              extract: true,
              extract_path: '/opt',
              creates: binary,
              checksum: '32ff269f2ca5708e2aa8209c715192efcc32f87bd575cae50a76d391a484976e',
              checksum_type: 'sha256',
              checksum_verify: true,
            )
        }

        it {
          is_expected.to contain_file('/usr/local/bin/smartctl_exporter')
            .with(ensure: 'link', target: binary)
            .that_requires("Archive[/tmp/#{asset}]")
        }

        it {
          is_expected.to contain_systemd__manage_unit('smartctl_exporter.service')
            .with(enable: true, active: true)
            .that_subscribes_to('File[/usr/local/bin/smartctl_exporter]')
            .with_service_entry(
              'Type' => 'simple',
              'User' => 'root',
              'ExecStart' => '/usr/local/bin/smartctl_exporter --web.listen-address=:9633 --web.telemetry-path=/metrics ' \
                             '--smartctl.path=/usr/sbin/smartctl --smartctl.interval=60s --smartctl.powermode-check=standby',
              'Restart' => 'on-failure',
              'RestartSec' => '5',
              'NoNewPrivileges' => true,
              'ProtectSystem' => 'strict',
              'ProtectHome' => true,
              'PrivateTmp' => true,
              'ProtectControlGroups' => true,
              'ProtectKernelModules' => true,
              'RestrictSUIDSGID' => true,
              'LockPersonality' => true,
            )
        }

        # Independent of the node_exporter class.
        it { is_expected.not_to contain_class('node_exporter') }
      end

      context 'with listen addresses, disks and extra flags' do
        let(:params) do
          {
            listen_address: ['192.0.2.10', '2001:db8::10'],
            port: 9700,
            interval: '120s',
            powermode_check: 'never',
            devices: ['/dev/sda', '/dev/nvme0'],
            extra_args: ['--log.level=warn'],
          }
        end

        it 'passes them on the command line, in order' do
          entry = catalogue.resource('Systemd::Manage_unit', 'smartctl_exporter.service')[:service_entry]
          expect(entry['ExecStart']).to eq(
            '/usr/local/bin/smartctl_exporter --web.listen-address=192.0.2.10:9700 ' \
            '--web.listen-address=[2001:db8::10]:9700 --web.telemetry-path=/metrics ' \
            '--smartctl.path=/usr/sbin/smartctl --smartctl.interval=120s --smartctl.powermode-check=never ' \
            '--smartctl.device=/dev/sda --smartctl.device=/dev/nvme0 --log.level=warn',
          )
        end
      end

      context 'without the package and the service' do
        let(:params) { { manage_smartmontools: false, manage_service: false } }

        it { is_expected.to compile.with_all_deps }
        it { is_expected.not_to contain_package('smartmontools') }
        it { is_expected.not_to contain_systemd__manage_unit('smartctl_exporter.service') }
        it { is_expected.to contain_file('/usr/local/bin/smartctl_exporter') }
      end

      context 'with an explicit checksum and a mirror' do
        let(:params) { { checksum: 'abc123', source_url: 'https://mirror.example.org/smartctl_exporter' } }

        it {
          is_expected.to contain_archive("/tmp/#{asset}")
            .with(source: "https://mirror.example.org/smartctl_exporter/#{asset}", checksum: 'abc123')
        }
      end

      context 'with a version whose digest is unknown' do
        let(:params) { { version: '9.9.9' } }

        it { is_expected.to compile.and_raise_error(%r{no sha256 digest known for smartctl_exporter-9\.9\.9\.linux-amd64\.tar\.gz}) }
      end
    end
  end
end
