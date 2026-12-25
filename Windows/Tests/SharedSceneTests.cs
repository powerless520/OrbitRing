using System;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.Json;
using OrbitRing;

internal static class SharedSceneTests
{
    public static void Run()
    {
        string actual = RustCore.SupportsScenes ? "rust" : "native";
        string expected = Environment.GetEnvironmentVariable("ORBITRING_EXPECT_SCENES")
            ?? Environment.GetEnvironmentVariable("ORBITRING_EXPECT_ENGINE");
        if (!string.IsNullOrEmpty(expected) && expected != actual)
            throw new Exception($"Scene engine: expected {expected}, got {actual}");

        using var file = JsonDocument.Parse(File.ReadAllBytes("Shared/Fixtures/scenes.json"));
        int cases = 0, names = 0;
        foreach (var item in file.RootElement.GetProperty("cases").EnumerateArray()) {
            string id = item.GetProperty("id").GetString();
            string input = item.GetProperty("scene").GetRawText();
            int error = item.GetProperty("error").GetInt32();
            if (error != 0) {
                try {
                    SceneRecipe.Parse(input);
                    throw new Exception("Unexpected scene accepted: " + id);
                } catch (InvalidDataException ex) {
                    if (RustCore.SupportsScenes && !Equals(ex.Data["OrbitRingScene"], error))
                        throw new Exception("Wrong scene error: " + id, ex);
                }
            } else {
                var recipe = SceneRecipe.Parse(input);
                var slots = item.GetProperty("slots").EnumerateArray().Select(s => s.GetString());
                var draft = ImportDraft.Preview(ImportLink.ForScene(recipe), new Settings()).Scene;
                if (!recipe.Slots.SequenceEqual(slots) || recipe.Export() != draft.recipe.Export() ||
                    draft.bindings.Count != 0 || draft.copyText || draft.prefill || draft.shortcut != 0)
                    throw new Exception("Not a portable scene: " + id);
            }
            cases++;
        }
        foreach (var item in file.RootElement.GetProperty("names").EnumerateArray()) {
            if (!RustCore.SupportsScenes && item.TryGetProperty("rustOnly", out var only) && only.GetBoolean()) continue;
            var settings = new Settings();
            foreach (var prior in item.GetProperty("existing").EnumerateArray())
                settings.scenes.Add(new Scene { recipe = new SceneRecipe { name = prior.GetString() } });
            string value = ImportDraft.SceneName(item.GetProperty("requested").GetString(), settings);
            if (value != item.GetProperty("expected").GetString())
                throw new Exception("Unexpected scene name: " + value);
            names++;
        }
        if (cases == 0 || names == 0) throw new Exception("Empty shared scene fixtures");
        Console.WriteLine($"Scene engine: {actual}, {cases} recipes and {names} names passed");
    }

    public static void Exchange(string input, string output)
    {
        var actual = SceneRecipe.Parse(File.ReadAllText(input));
        var expected = SceneRecipe.Parse(File.ReadAllText("Windows/Examples/Scenes/08-learn.json"));
        if (actual.Export() != expected.Export()) throw new Exception("Scene round trip failed");
        File.WriteAllText(output, actual.Export(), new UTF8Encoding(false));
    }
}
