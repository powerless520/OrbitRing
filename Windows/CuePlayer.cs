using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Media;

namespace OrbitRing
{
    internal sealed class CuePlayer : IDisposable
    {
        private readonly Settings settings;
        private readonly string directory;
        private readonly Stopwatch hover = new Stopwatch();
        private readonly Dictionary<SoundSlot, byte[]> custom = new Dictionary<SoundSlot, byte[]>();
        private readonly Dictionary<SoundSlot, SoundPlayer> cache = new Dictionary<SoundSlot, SoundPlayer>();
        private string tone;
        private int volume;

        public CuePlayer(Settings model, string folder)
        {
            settings = model; directory = folder;
            if (directory == null) return; // Rendering tests use no device or user data.
            foreach (SoundSlot slot in Enum.GetValues(typeof(SoundSlot))) {
                try {
                    if (File.Exists(FileFor(slot))) custom[slot] = WaveClip.Read(FileFor(slot), slot);
                } catch (IOException) { }
                  catch (UnauthorizedAccessException) { }
                  catch (InvalidDataException) { }
            }
        }

        private string FileFor(SoundSlot slot) => Path.Combine(directory, slot.ToString() + ".wav");
        public bool IsCustom(SoundSlot slot) => custom.ContainsKey(slot);

        public void Replace(SoundSlot slot, string path)
        {
            var bytes = WaveClip.Read(path, slot);
            Directory.CreateDirectory(directory);
            var destination = FileFor(slot);
            var temp = destination + "." + Guid.NewGuid().ToString("N") + ".tmp";
            try {
                File.WriteAllBytes(temp, bytes);
                if (File.Exists(destination)) File.Replace(temp, destination, null);
                else File.Move(temp, destination);
            } finally { if (File.Exists(temp)) File.Delete(temp); }
            custom[slot] = bytes;
            ResetCache();
        }

        public void Restore(SoundSlot slot)
        {
            File.Delete(FileFor(slot));
            custom.Remove(slot); ResetCache();
        }

        public void ResetCache()
        {
            foreach (var player in cache.Values) { player.Stop(); player.Dispose(); }
            cache.Clear();
            tone = settings.look.soundTheme;
            volume = settings.volume ?? 42;
        }

        public void Play(SoundSlot slot)
        {
            if (directory == null || !settings.sound || settings.volume == 0) return;
            if (slot == SoundSlot.Hover) {
                if (hover.IsRunning && hover.ElapsedMilliseconds < 55) return;
                hover.Restart();
            }
            try {
                if (volume != settings.volume || tone != settings.look.soundTheme) ResetCache();
                if (!cache.TryGetValue(slot, out var player)) {
                    if (!custom.TryGetValue(slot, out var bytes)) bytes = WaveClip.BuiltIn(slot, tone);
                    player = new SoundPlayer(new MemoryStream(WaveClip.Scale(bytes, volume), false));
                    player.Load();
                    cache.Add(slot, player);
                }
                player.Play();
            } catch (Exception ex) when (ex is InvalidOperationException || ex is IOException ||
                                         ex is TimeoutException || ex is System.ComponentModel.Win32Exception) {
                // Losing the audio device must never interrupt a gesture.
            }
        }

        public void Dispose() { ResetCache(); }
    }
}
