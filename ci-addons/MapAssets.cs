using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using UnityEditor;
using UnityEngine;

// Mobile budget pass for an imported environment package.
// Nothing here touches Assets/BattlefieldFPS.
public static class MapAssets
{
    static readonly string[] Skip = { "BattlefieldFPS", "CI", "CIAddons", "NightfallAddons", "Editor", "Builds", "Scenes" };

    static List<string> Roots()
    {
        var list = new List<string>();
        if (!Directory.Exists("Assets")) return list;
        foreach (var d in Directory.GetDirectories("Assets"))
        {
            var n = Path.GetFileName(d);
            if (Array.IndexOf(Skip, n) >= 0) continue;
            list.Add(d.Replace('\\', '/'));
        }
        return list;
    }

    [MenuItem("NIGHTFALL CI/Compress imported textures for Android")]
    public static void CompressImported()
    {
        var roots = Roots();
        Debug.Log("MAPASSETS: roots = " + string.Join(", ", roots.ToArray()));
        var guids = AssetDatabase.FindAssets("t:Texture2D", roots.ToArray());
        int changed = 0;
        long before = 0, after = 0;
        foreach (var g in guids)
        {
            var path = AssetDatabase.GUIDToAssetPath(g);
            var ti = AssetImporter.GetAtPath(path) as TextureImporter;
            if (ti == null) continue;
            int max = Mathf.Min(ti.maxTextureSize, 1024);
            if (ti.maxTextureSize > max) { ti.maxTextureSize = max; changed++; }
            if (!ti.mipmapEnabled) { ti.mipmapEnabled = true; changed++; }
            var s = ti.GetPlatformTextureSettings("Android");
            s.name = "Android";
            s.overridden = true;
            s.maxTextureSize = max;
            s.format = TextureImporterFormat.ASTC_6x6;
            s.textureCompression = TextureImporterCompression.Compressed;
            s.compressionQuality = 50;
            ti.SetPlatformTextureSettings(s);
            ti.SaveAndReimport();
            changed++;
        }
        // meshes: lightmap uvs on, animation off, no cpu read
        var meshGuids = AssetDatabase.FindAssets("t:Model", roots.ToArray());
        foreach (var g in meshGuids)
        {
            var path = AssetDatabase.GUIDToAssetPath(g);
            var mi = AssetImporter.GetAtPath(path) as ModelImporter;
            if (mi == null) continue;
            mi.generateSecondaryUV = true;
            mi.importAnimation = false;
            mi.isReadable = false;
            mi.meshCompression = ModelImporterMeshCompression.Medium;
            mi.SaveAndReimport();
        }
        AssetDatabase.Refresh();
        Debug.Log("MAPASSETS: textures=" + guids.Length + " changed=" + changed + " models=" + meshGuids.Length);
    }

    [MenuItem("NIGHTFALL CI/Inventory")]
    public static void Inventory()
    {
        var roots = Roots();
        var guids = AssetDatabase.FindAssets("t:Texture2D", roots.ToArray());
        long bytes = 0; int biggest = 0;
        foreach (var g in guids)
        {
            var p = AssetDatabase.GUIDToAssetPath(g);
            var fi = new FileInfo(p);
            if (fi.Exists) bytes += fi.Length;
            var ti = AssetImporter.GetAtPath(p) as TextureImporter;
            if (ti != null && ti.maxTextureSize > biggest) biggest = ti.maxTextureSize;
        }
        long tris = 0;
        foreach (var g in AssetDatabase.FindAssets("t:Mesh", roots.ToArray()))
        {
            var m = AssetDatabase.LoadAssetAtPath<Mesh>(AssetDatabase.GUIDToAssetPath(g));
            if (m != null) tris += m.triangles.Length / 3;
        }
        var scenes = new List<string>();
        foreach (var g in AssetDatabase.FindAssets("t:Scene", roots.ToArray()))
            scenes.Add(AssetDatabase.GUIDToAssetPath(g));
        Debug.Log("NIGHTFALL-INVENTORY: textures=" + guids.Length + " textureMB=" + (bytes / (1024 * 1024)) +
                  " biggestTexture=" + biggest + " meshes_tris=" + tris +
                  " scenes=" + string.Join(" | ", scenes.ToArray()) + " roots=" + string.Join(",", roots.ToArray()));
    }
}
