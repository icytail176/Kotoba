"""Create a new disposable schema-4 profile with the original W2 importer."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
W2 = '40b9f6ee551ee98d5951c34a88efefcae312fffb'
SEED = """
#[test]
fn seed_w2_profile() -> Result<(), Box<dyn std::error::Error>> {
    let profile = std::path::PathBuf::from(std::env::var("KOTOBA_W2_PROFILE")?);
    std::fs::create_dir(&profile)?;
    let mut database = db::Database::open_app_data(&profile)?;
    let now = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH)?;
    database.import_builtin(&vocabulary::Manifest::embedded()?, db::models::Timestamp(now.as_micros().try_into()?))?;
    Ok(())
}
"""


def seed(profile):
    if profile.exists():
        raise FileExistsError(profile)
    target = Path(os.environ.get('CARGO_TARGET_DIR', ROOT / 'windows/src-tauri/target'))
    with tempfile.TemporaryDirectory(prefix='kotoba-w2-') as directory:
        work = Path(directory)
        archive = work / 'w2.tar'
        subprocess.run(['git', 'archive', '-o', archive, W2, 'windows/src-tauri',
                        'windows/tests/fixtures', 'shared/vocabulary'], cwd=ROOT, check=True)
        subprocess.run(['tar', '-xf', archive, '-C', work], check=True)
        assets = work / 'windows/build'
        assets.mkdir()
        (assets / 'index.html').write_text('<!doctype html><title>Test</title>', encoding='utf-8')
        package = work / 'windows/src-tauri'
        with (package / 'src/lib.rs').open('a', encoding='utf-8') as file:
            file.write(SEED)
        env = dict(os.environ, CARGO_TARGET_DIR=str(target.resolve()), KOTOBA_W2_PROFILE=str(profile))
        subprocess.run(['cargo', 'test', '--locked', '--offline', '--lib', 'seed_w2_profile',
                        '--', '--exact'], env=env, cwd=package, check=True)
        if not (profile / 'kotoba.sqlite3').is_file():
            raise RuntimeError('W2 did not create a database')


if __name__ == '__main__':
    seed(Path(sys.argv[1]).resolve())
