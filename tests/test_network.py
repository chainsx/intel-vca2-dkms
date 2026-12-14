# SPDX-License-Identifier: GPL-2.0
import runpy
import tempfile
import unittest
from pathlib import Path
from xml.etree import ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
net = runpy.run_path(str(ROOT / 'apps/scripts/vca-net'))
plan = net['plan']


class HostNetwork(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.net = Path(tmp.name)
        plan.__globals__['NET'] = self.net
        self.dev = self.net / 'enp4s0'
        (self.dev / 'device').mkdir(parents=True)
        (self.dev / 'device/driver').symlink_to('/drivers/vca_virtio_net')
        (self.dev / 'address').write_text('fe:00:00:00:01:01\n')
        self.root = ET.parse(ROOT / 'apps/vca_config.d/vca_config.xml').getroot()
        self.cpu = self.root.find('card/cpu')

    def test_discovery(self):
        self.assertEqual(list(net['links']()), [((0, 0), self.dev)])
        (self.dev / 'device/driver').unlink()
        self.assertEqual(list(net['links']()), [])

    def test_defaults(self):
        for card in range(8):
            for cpu in range(3):
                commands = plan(self.root, card, cpu, self.dev)
                self.assertEqual([c[0] for c in commands], ['link', 'addr', 'link'])
                self.assertIn('replace', commands[1])
        self.assertIn('172.31.1.254/24', plan(self.root, 0, 0, self.dev)[1])

    def test_off_link(self):
        self.cpu.find('host-mask').text = '32'
        self.assertEqual(plan(self.root, 0, 0, self.dev)[-1],
                         ['route', 'replace', '172.31.1.1/32', 'dev', self.dev.name])

    def test_bridge(self):
        self.cpu.find('bridge-interface').text = 'br0'
        with self.assertRaises(ValueError):
            plan(self.root, 0, 0, self.dev)
        (self.net / 'br0/bridge').mkdir(parents=True)
        (self.net / 'br0/mtu').write_text('1500')
        commands = plan(self.root, 0, 0, self.dev)
        self.assertEqual(commands[0][-1], '1500')
        self.assertEqual(commands[1][-2:], ['master', 'br0'])
        self.assertTrue(all(c[0] == 'link' for c in commands))

    def test_invalid(self):
        self.cpu.find('host-mask').text = '33'
        with self.assertRaises(ValueError):
            plan(self.root, 0, 0, self.dev)
        with self.assertRaises(ValueError):
            plan(self.root, 9, 0, self.dev)


if __name__ == '__main__':
    unittest.main()
