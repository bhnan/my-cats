import csv
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]

def load(name):
    spec = importlib.util.spec_from_file_location(name, ROOT / f'{name}.py')
    module = importlib.util.module_from_spec(spec);spec.loader.exec_module(module)
    return module

phase = load('m9-phase')
report = load('m9-report')

class M9MeasurementTests(unittest.TestCase):
    def fixture(self, path, scenario='s1'):
        for number in range(1, 4):
            for index, state in enumerate(('off', 'on')):
                stem = f'{scenario}-r{number}-{state}'
                start = f'2026-11-28T00:{(number-1)*2+index:02d}:00+00:00'
                end = f'2026-11-28T00:{(number-1)*2+index:02d}:59+00:00'
                (path/f'{stem}.json').write_text(json.dumps({'scenario':scenario,'round':number,'phase':state,'valid':True,'started_utc':start,'finished_utc':end}))
                with (path/f'{stem}.csv').open('w',newline='') as f:
                    writer=csv.writer(f);writer.writerow(['timestamp_utc','elapsed_seconds','interval_seconds','process_cpu_percent','process_rss_mib','windowserver_cpu_percent'])
                    for n in range(25): writer.writerow(['2026-11-28T00:00:00Z',2*(n+1),2, '8' if state=='on' else '', '90' if state=='on' else '', '12' if state=='on' else '7'])
    def test_three_pairs_and_150_seconds_are_not_five_minutes(self):
        with tempfile.TemporaryDirectory() as t:
            path=Path(t);self.fixture(path);result=report.summarize(path,'s1')
            self.assertEqual(result['cpu_mean'],8);self.assertEqual(result['rss_mean_mib'],90)
            self.assertEqual(result['ws_delta_mean'],5);self.assertEqual(result['on_sample_seconds'],150)
            self.assertFalse(result['five_minutes_sampled'])
    def test_rejects_short_csv(self):
        with tempfile.TemporaryDirectory() as t:
            path=Path(t);self.fixture(path);(path/'s1-r2-on.csv').write_text('bad\n')
            with self.assertRaisesRegex(ValueError,'25 samples'): report.summarize(path,'s1')
    def test_rejects_misordered_pairs(self):
        with tempfile.TemporaryDirectory() as t:
            path=Path(t);self.fixture(path);file=path/'s1-r2-on.json';data=json.loads(file.read_text());data['started_utc']='2026-11-28T00:01:00+00:00';file.write_text(json.dumps(data))
            with self.assertRaisesRegex(ValueError,'ordered'): report.summarize(path,'s1')
    def test_status_rejects_lock_login_and_missing_windows(self):
        self.assertIsNotNone(phase.invalid_status('locked=true frontID=com.apple.finder normalWindows=6','s1'))
        self.assertIsNotNone(phase.invalid_status('locked=unknown frontID=com.apple.loginwindow normalWindows=6','s1'))
        self.assertIsNotNone(phase.invalid_status('locked=unknown frontID=com.apple.finder normalWindows=4','s1'))
        self.assertIsNone(phase.invalid_status('locked=unknown frontID=com.apple.finder normalWindows=4','s2'))
    def test_pid_and_visual_guards(self):
        parser=phase.args_parser()
        a=parser.parse_args(['--out','/tmp/unused','--scenario','s1','--round','1','--phase','off'])
        with self.assertRaises(ValueError): phase.check_args(a)
        a.visually_confirmed_unlocked=True;a.pid=123
        with self.assertRaises(ValueError): phase.check_args(a)

if __name__ == '__main__': unittest.main()
