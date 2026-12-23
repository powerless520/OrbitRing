using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.Serialization;
using System.Text;

namespace OrbitRing
{
    // A separate, data-only interchange format. Never serialize Settings or audio with a theme.
    [DataContract]
    internal sealed class ThemeSpec
    {
        public const int MaxBytes = 16 * 1024;
        public static readonly Dictionary<string, string> Styles = new Dictionary<string, string> {
            { "classic", "经典" }, { "glass", "磨砂玻璃" }, { "neon", "霓虹" }, { "graphite", "极简暗色" }
        };
        public static readonly Dictionary<string, string> Motion = new Dictionary<string, string> {
            { "pop", "轻弹" }, { "fade", "淡入" }, { "spin", "旋入" }, { "off", "关闭" }
        };
        public static readonly Dictionary<string, string> Sounds = new Dictionary<string, string> {
            { "glass", "清透玻璃" }, { "tactile", "轻机械" }, { "synth", "电子脉冲" }
        };
        public static readonly Dictionary<string, int[]> Colors = new Dictionary<string, int[]> {
            { "violet", new[] { 0x9982ff, 0x593ced } }, { "blue", new[] { 0x59c4ff, 0x1461e7 } },
            { "green", new[] { 0x3cdabe, 0x00836f } }, { "orange", new[] { 0xffb04b, 0xe85114 } },
            { "pink", new[] { 0xff8fbe, 0xd83489 } }
        };

        [DataMember] public string format = "OrbitRingTheme";
        [DataMember] public int version = 1;
        [DataMember] public string theme = "classic";
        [DataMember] public string tint = "violet";
        [DataMember(EmitDefaultValue = false)] public int? customRGB;
        [DataMember] public string motion = "pop";
        [DataMember] public int durationMS = 140;
        [DataMember] public int frostPercent = 63;
        [DataMember] public string soundTheme = "glass";

        public int ColorValue => customRGB ?? Colors[tint][1];
        public int LightValue => customRGB ?? Colors[tint][0];
        public bool IsDark => theme == "neon" || theme == "graphite";
        public string ColorText => "#" + ColorValue.ToString("X6");
        public ThemeSpec Copy() => (ThemeSpec)MemberwiseClone();
        public bool Valid => format == "OrbitRingTheme" && version == 1 &&
            theme != null && Styles.ContainsKey(theme) && tint != null && Colors.ContainsKey(tint) &&
            motion != null && Motion.ContainsKey(motion) && soundTheme != null && Sounds.ContainsKey(soundTheme) &&
            durationMS >= 80 && durationMS <= 320 && frostPercent >= 38 && frostPercent <= 92 &&
            (!customRGB.HasValue || (customRGB >= 0 && customRGB <= 0xffffff));

        public static ThemeSpec Import(byte[] bytes)
        {
            try {
                var value = Json.Read<ThemeSpec>(bytes, MaxBytes);
                if (!value.Valid) throw new InvalidDataException("主题版本、颜色或动效参数无效。");
                return value;
            } catch (SerializationException) { throw new InvalidDataException("无法识别主题，请使用 OrbitRing 主题 JSON 文件。"); }
        }

        public byte[] Export()
        {
            if (!Valid) throw new InvalidDataException("请检查主题参数。");
            return Json.Write(this);
        }

        public static ThemeSpec Read(string path)
        {
            using (var file = File.OpenRead(path)) {
                if (file.Length < 1 || file.Length > MaxBytes) throw new InvalidDataException("主题文件不能超过 16 KB。");
                using (var reader = new BinaryReader(file)) return Import(reader.ReadBytes(MaxBytes));
            }
        }
    }

    internal enum SoundSlot { Open, Hover, Confirm, Cancel }

    internal static class WaveClip
    {
        public const int MaxBytes = 2 * 1024 * 1024;
        private const int SampleRate = 44100;
        private static string Tag(byte[] data, int index) => Encoding.ASCII.GetString(data, index, 4);

        public static byte[] Read(string path, SoundSlot slot)
        {
            using (var file = File.OpenRead(path)) {
                if (file.Length > MaxBytes) throw new InvalidDataException("文件不能超过 2 MB。");
                using (var reader = new BinaryReader(file)) return Normalize(reader.ReadBytes(MaxBytes), slot);
            }
        }

        // Copy only PCM samples, omitting source metadata and ancillary chunks.
        public static byte[] Normalize(byte[] bytes, SoundSlot slot)
        {
            const string formatError = "请选择 16 位 PCM WAV 音频，支持单声道或双声道。";
            if (bytes == null || bytes.Length < 44 || bytes.Length > MaxBytes || Tag(bytes, 0) != "RIFF" ||
                Tag(bytes, 8) != "WAVE" || BitConverter.ToUInt32(bytes, 4) != bytes.Length - 8)
                throw new InvalidDataException(formatError);

            int rate = 0, channels = 0, offset = 0, length = 0;
            for (int i = 12; i <= bytes.Length - 8;) {
                string tag = Tag(bytes, i);
                int n = BitConverter.ToInt32(bytes, i + 4);
                i += 8;
                if (n < 0 || n > bytes.Length - i) throw new InvalidDataException(formatError);
                if (tag == "fmt ") {
                    if (n < 16 || rate != 0 || BitConverter.ToUInt16(bytes, i) != 1 ||
                        BitConverter.ToUInt16(bytes, i + 14) != 16) throw new InvalidDataException(formatError);
                    channels = BitConverter.ToUInt16(bytes, i + 2);
                    rate = BitConverter.ToInt32(bytes, i + 4);
                    if ((channels != 1 && channels != 2) || rate < 8000 || rate > 192000 ||
                        BitConverter.ToUInt16(bytes, i + 12) != channels * 2 ||
                        BitConverter.ToInt32(bytes, i + 8) != channels * 2 * rate) throw new InvalidDataException(formatError);
                } else if (tag == "data") {
                    if (offset != 0) throw new InvalidDataException(formatError);
                    offset = i; length = n;
                }
                i += n + (n & 1);
            }
            if (rate == 0 || length == 0 || length % (channels * 2) != 0) throw new InvalidDataException(formatError);
            if (length > rate * channels * (slot == SoundSlot.Hover ? 1 : 4))
                throw new InvalidDataException(slot == SoundSlot.Hover ? "切换音效最长 0.5 秒。" : "音效最长 2 秒。");
            var output = Header(length, rate, channels);
            Buffer.BlockCopy(bytes, offset, output, 44, length);
            return output;
        }

        private static byte[] Header(int size, int rate, int channels)
        {
            byte[] bytes = new byte[size + 44];
            using (var writer = new BinaryWriter(new MemoryStream(bytes))) {
                writer.Write(Encoding.ASCII.GetBytes("RIFF")); writer.Write(size + 36);
                writer.Write(Encoding.ASCII.GetBytes("WAVEfmt ")); writer.Write(16);
                writer.Write((short)1); writer.Write((short)channels);
                writer.Write(rate); writer.Write(rate * channels * 2); writer.Write((short)(channels * 2));
                writer.Write((short)16); writer.Write(Encoding.ASCII.GetBytes("data")); writer.Write(size);
            }
            return bytes;
        }

        public static byte[] Scale(byte[] normalized, int volume)
        {
            var bytes = (byte[])normalized.Clone();
            int gain = Math.Min(100, Math.Max(0, volume));
            for (int i = 44; i < bytes.Length; i += 2) {
                int sample = BitConverter.ToInt16(bytes, i) * gain / 100;
                bytes[i] = (byte)sample;
                bytes[i + 1] = (byte)(sample >> 8);
            }
            return bytes;
        }

        public static byte[] BuiltIn(SoundSlot slot, string tone)
        {
            double[] initial = { 523.25, 880, 659.25, 392 };
            double[] second = { 784, 0, 1046.5, 261.63 };
            double[] durations = { .155, .072, .205, .125 };
            int samples = (int)(SampleRate * durations[(int)slot]);
            var result = Header(samples * 2, SampleRate, 1);
            double pitch = tone == "tactile" ? .51 : tone == "synth" ? .74 : 1.0;
            double decay = (slot == SoundSlot.Hover ? .009 : .029) * (tone == "tactile" ? .49 : 1.0);
            double Pulse(double t, double frequency)
            {
                if (t < 0 || frequency == 0) return 0;
                double p = 2 * Math.PI * frequency * pitch * t;
                double sound;
                if (tone == "synth") {
                    double sweep = 2.7 * (1 - Math.Exp(-t / .009)) * (slot == SoundSlot.Cancel ? 1 : -1);
                    sound = (Math.Sin(p + sweep) + .24 * Math.Sin(2 * (p + sweep))) * (.83 + .17 * Math.Cos(238.76 * t));
                } else if (tone == "tactile") {
                    sound = Math.Sin(p + 1.4 * (1 - Math.Exp(-t / .003))) + .35 * Math.Sin(3.12 * p);
                } else {
                    sound = Math.Sin(p) + (.21 * Math.Sin(2.76 * p) + .09 * Math.Sin(4.13 * p)) * Math.Exp(-t / .009);
                }
                return sound * Math.Min(1, t / (tone == "tactile" ? .00055 : .0024)) * Math.Exp(-t / decay);
            }
            for (int i = 0; i < samples; ++i) {
                double t = (double)i / SampleRate;
                double sample = Pulse(t, initial[(int)slot]) + .68 * Pulse(t - (slot == SoundSlot.Confirm ? .046 : .027), second[(int)slot]);
                int value = (int)(sample * (slot == SoundSlot.Hover ? 4400 : 6800) * Math.Min(1, (samples - i - 1) / 260.0));
                result[44 + i * 2] = (byte)value;
                result[45 + i * 2] = (byte)(value >> 8);
            }
            return result;
        }
    }
}
