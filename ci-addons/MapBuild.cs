using System;
using System.Collections.Generic;
using System.IO;
using UnityEditor;
using UnityEditor.Build.Reporting;
using UnityEditor.SceneManagement;
using UnityEngine;
using UnityEngine.Rendering;
using UnityEngine.SceneManagement;

// Assembles the CC0 factory map around the player and builds the APK.
// Nothing under Assets/BattlefieldFPS is edited: the map is added as new objects in his scene.
public static class MapBuild
{
    const string ScenePath = "Assets/BattlefieldFPS/Scenes/ConquestDesert.unity";
    const string MenuItem = "Battlefield FPS/Build Demo Conquest Scene (Mobile)";
    const string OutDir = "Builds";
    const string OutApk = OutDir + "/Nightfall.apk";
    const string Src = "Assets/MapSource";
    const string MatDir = "Assets/MapGenerated";

    [MenuItem("NIGHTFALL CI/Build APK with the factory map")]
    public static void BuildApkWithMap()
    {
        bool ran = EditorApplication.ExecuteMenuItem(MenuItem);
        Debug.Log("MAPBUILD: his scene menu item ran = " + ran);
        if (!File.Exists(ScenePath))
        {
            Debug.LogError("MAPBUILD: " + ScenePath + " was not written");
            EditorApplication.Exit(3);
            return;
        }

        Scene scene = EditorSceneManager.OpenScene(ScenePath, OpenSceneMode.Single);
        try { SceneProbe.Dump(); } catch (Exception e) { Debug.LogWarning("MAPBUILD: probe failed: " + e.Message); }

        ConfigureImportedAssets();
        BuildFactory();

        EditorSceneManager.MarkSceneDirty(scene);
        EditorSceneManager.SaveScene(scene);
        Debug.Log("MAPBUILD: scene saved with the factory map");

        Directory.CreateDirectory(OutDir);
        PlayerSettings.companyName = "Sostawy";
        PlayerSettings.productName = "NIGHTFALL";
        PlayerSettings.SetApplicationIdentifier(BuildTargetGroup.Android, "com.sostawy.nightfall");
        PlayerSettings.defaultInterfaceOrientation = UIOrientation.LandscapeLeft;
        PlayerSettings.allowedAutorotateToPortrait = false;
        PlayerSettings.allowedAutorotateToPortraitUpsideDown = false;
        PlayerSettings.allowedAutorotateToLandscapeLeft = true;
        PlayerSettings.allowedAutorotateToLandscapeRight = true;
        // Mono on Android only allows ARMv7; ARM64 + x86_64 need IL2CPP (this is how the phone build works too).
        PlayerSettings.SetScriptingBackend(BuildTargetGroup.Android, ScriptingImplementation.IL2CPP);
        PlayerSettings.SetManagedStrippingLevel(BuildTargetGroup.Android, ManagedStrippingLevel.Disabled);
        PlayerSettings.Android.targetArchitectures = AndroidArchitecture.ARM64 | AndroidArchitecture.X86_64;
        Debug.Log("MAPBUILD: architectures=" + PlayerSettings.Android.targetArchitectures +
                  " backend=" + PlayerSettings.GetScriptingBackend(BuildTargetGroup.Android));
        PlayerSettings.Android.bundleVersionCode = 1;
        PlayerSettings.bundleVersion = "0.1.0";

        EditorBuildSettings.scenes = new[] { new EditorBuildSettingsScene(ScenePath, true) };
        if (!EditorUserBuildSettings.SwitchActiveBuildTarget(BuildTargetGroup.Android, BuildTarget.Android))
        {
            Debug.LogError("MAPBUILD: could not switch to Android");
            EditorApplication.Exit(4);
            return;
        }

        var options = new BuildPlayerOptions
        {
            scenes = new[] { ScenePath },
            locationPathName = OutApk,
            target = BuildTarget.Android,
            targetGroup = BuildTargetGroup.Android,
            options = BuildOptions.None
        };
        BuildReport report = BuildPipeline.BuildPlayer(options);
        BuildSummary s = report.summary;
        Debug.Log("NIGHTFALL: RESULT " + s.result + " bytes=" + s.totalSize + " errors=" + s.totalErrors + " warnings=" + s.totalWarnings + " time=" + s.totalTime);
        if (s.result != BuildResult.Succeeded)
        {
            Debug.LogError("NIGHTFALL: BUILD FAILED " + s.result);
            EditorApplication.Exit(1);
        }
    }

    static void ConfigureImportedAssets()
    {
        if (!Directory.Exists(Src)) { Debug.LogWarning("MAPBUILD: no " + Src); return; }
        AssetDatabase.Refresh();
        int tex = 0, mod = 0;
        foreach (string f in Directory.GetFiles(Src, "*.*", SearchOption.AllDirectories))
        {
            string p = f.Replace('\\', '/');
            string ext = Path.GetExtension(p).ToLowerInvariant();
            if (ext == ".jpg" || ext == ".jpeg" || ext == ".png" || ext == ".exr")
            {
                if (AssetImporter.GetAtPath(p) == null) AssetDatabase.ImportAsset(p, ImportAssetOptions.ForceUpdate);
                var ti = AssetImporter.GetAtPath(p) as TextureImporter;
                if (ti == null) { Debug.LogWarning("MAPBUILD: no texture importer for " + p); continue; }
                ti.maxTextureSize = 512;
                ti.mipmapEnabled = true;
                if (p.Contains("_nor_")) ti.textureType = TextureImporterType.NormalMap;
                TextureImporterPlatformSettings ps = ti.GetPlatformTextureSettings("Android");
                ps.name = "Android";
                ps.overridden = true;
                ps.maxTextureSize = 512;
                ps.format = TextureImporterFormat.ASTC_6x6;
                ps.textureCompression = TextureImporterCompression.Compressed;
                ti.SetPlatformTextureSettings(ps);
                ti.SaveAndReimport();
                tex++;
            }
            else if (ext == ".fbx")
            {
                if (AssetImporter.GetAtPath(p) == null) AssetDatabase.ImportAsset(p, ImportAssetOptions.ForceUpdate);
                var mi = AssetImporter.GetAtPath(p) as ModelImporter;
                if (mi == null) continue;
                mi.generateSecondaryUV = true;
                mi.importAnimation = false;
                mi.isReadable = false;
                mi.meshCompression = ModelImporterMeshCompression.Medium;
                mi.SaveAndReimport();
                mod++;
            }
        }
        AssetDatabase.Refresh();
        Debug.Log("MAPBUILD: configured textures=" + tex + " models=" + mod);
    }

    static void BuildFactory()
    {
        Transform anchor = FindAnchor();
        if (anchor == null) { Debug.LogError("MAPBUILD: no anchor found (no CharacterController and no camera)"); return; }

        float floorY = anchor.position.y - 0.05f;
        Vector3 c = new Vector3(anchor.position.x, floorY, anchor.position.z);
        Debug.Log("MAPBUILD: anchor=" + anchor.name + " at " + anchor.position.ToString("F2") + " floor=" + floorY.ToString("F2"));
        ReportSpawnMarkers();

        var root = new GameObject("FactoryMap");

        Material floorMat = MakeMaterial("FactoryConcreteFloor", Src + "/_textures/concrete_floor_02.jpg", new Vector2(26f, 26f), 0.10f, 0.02f);
        Material wallMat = MakeMaterial("FactoryConcreteWall", Src + "/_textures/concrete_panels.jpg", new Vector2(14f, 3f), 0.08f, 0.04f);

        GameObject floor = GameObject.CreatePrimitive(PrimitiveType.Plane);
        floor.name = "FactoryFloor";
        floor.transform.SetParent(root.transform, true);
        floor.transform.position = c;
        floor.transform.localScale = new Vector3(12f, 1f, 12f); // 120 m x 120 m
        floor.GetComponent<Renderer>().sharedMaterial = floorMat;

        AddBox(root.transform, "WallNorth", c + new Vector3(0f, 5f, 60f), new Vector3(121f, 10f, 0.6f), wallMat);
        AddBox(root.transform, "WallSouth", c + new Vector3(0f, 5f, -60f), new Vector3(121f, 10f, 0.6f), wallMat);
        AddBox(root.transform, "WallEast", c + new Vector3(60f, 5f, 0f), new Vector3(0.6f, 10f, 121f), wallMat);
        AddBox(root.transform, "WallWest", c + new Vector3(-60f, 5f, 0f), new Vector3(0.6f, 10f, 121f), wallMat);

        for (int i = -2; i <= 2; i++)
            for (int j = -2; j <= 2; j++)
            {
                Vector3 p = c + new Vector3(i * 24f, 5f, j * 24f);
                if (Vector3.Distance(new Vector3(p.x, c.y, p.z), c) < 6f) continue;
                AddBox(root.transform, "Column_" + i + "_" + j, p, new Vector3(1.4f, 10f, 1.4f), wallMat);
            }

        SpawnProp(root.transform, "barrel_03", c, 1.05f, 14, 5f, 52f);
        SpawnProp(root.transform, "cardboard_box_01", c, 0.75f, 16, 4f, 52f);
        SpawnProp(root.transform, "metal_tool_chest", c, 1.0f, 5, 6f, 45f);
        SpawnProp(root.transform, "drill_press_01", c, 1.8f, 3, 8f, 42f);
        SpawnProp(root.transform, "concrete_road_barrier", c, 0.9f, 8, 6f, 50f);
        SpawnProp(root.transform, "industrial_storage_cart", c, 1.2f, 4, 5f, 45f);
        SpawnProp(root.transform, "modular_industrial_pipes_01", c, 3.2f, 6, 10f, 50f);
        SpawnProp(root.transform, "modular_airduct_circular_01", c, 1.4f, 5, 12f, 45f);
        SpawnProp(root.transform, "modular_factory_facade", c, 6.0f, 8, 30f, 56f);
        SpawnHanging(root.transform, "caged_hanging_light", c, 6.5f, 9, 12f, 40f);

        for (int i = 0; i < 9; i++)
        {
            var lgo = new GameObject("WorkLight_" + i);
            lgo.transform.SetParent(root.transform, true);
            lgo.transform.position = new Vector3(c.x + ((i % 3) - 1) * 30f, c.y + 7.6f, c.z + ((i / 3) - 1) * 30f);
            var l = lgo.AddComponent<Light>();
            l.type = LightType.Point;
            l.range = 28f;
            l.intensity = 2.8f;
            l.color = new Color(1f, 0.93f, 0.82f);
            l.shadows = LightShadows.None;
        }

        RenderSettings.fog = true;
        RenderSettings.fogMode = FogMode.ExponentialSquared;
        RenderSettings.fogDensity = 0.009f;
        RenderSettings.fogColor = new Color(0.045f, 0.05f, 0.055f);
        RenderSettings.ambientMode = AmbientMode.Flat;
        RenderSettings.ambientLight = new Color(0.10f, 0.11f, 0.13f);
        Debug.Log("MAPBUILD: factory assembled around " + c.ToString("F1"));
    }

    static Transform FindAnchor()
    {
        var ccs = UnityEngine.Object.FindObjectsByType<CharacterController>(FindObjectsSortMode.None);
        if (ccs.Length > 0) { Debug.Log("MAPBUILD: anchor from CharacterController count=" + ccs.Length); return ccs[0].transform; }
        var cams = UnityEngine.Object.FindObjectsByType<Camera>(FindObjectsSortMode.None);
        foreach (var cam in cams) if (cam.CompareTag("MainCamera")) return cam.transform;
        if (cams.Length > 0) return cams[0].transform;
        return null;
    }

    static void ReportSpawnMarkers()
    {
        var all = UnityEngine.Object.FindObjectsByType<Transform>(FindObjectsSortMode.None);
        int n = 0;
        foreach (var t in all)
        {
            string nm = t.name.ToLowerInvariant();
            if (nm.Contains("spawn") || nm.Contains("player"))
            {
                Debug.Log("MAPBUILD: marker " + t.name + " at " + t.position.ToString("F2"));
                if (++n > 12) break;
            }
        }
    }

    static void AddBox(Transform root, string name, Vector3 center, Vector3 size, Material mat)
    {
        var go = GameObject.CreatePrimitive(PrimitiveType.Cube);
        go.name = name;
        go.transform.SetParent(root, true);
        go.transform.position = center;
        go.transform.localScale = size;
        go.GetComponent<Renderer>().sharedMaterial = mat;
    }

    static void SpawnProp(Transform root, string id, Vector3 c, float height, int count, float minR, float maxR)
    {
        GameObject prefab = AssetDatabase.LoadAssetAtPath<GameObject>(Src + "/" + id + "/" + id + "_1k.fbx");
        if (prefab == null) { Debug.LogWarning("MAPBUILD: missing " + id); return; }
        var rnd = new System.Random(id.Length * 7919 + count);
        for (int i = 0; i < count; i++)
        {
            GameObject go = (GameObject)PrefabUtility.InstantiatePrefab(prefab);
            go.transform.SetParent(root, true);
            double a = rnd.NextDouble() * Math.PI * 2.0;
            double r = minR + rnd.NextDouble() * (maxR - minR);
            go.transform.position = new Vector3(c.x + (float)Math.Cos(a) * (float)r, c.y + 40f, c.z + (float)Math.Sin(a) * (float)r);
            go.transform.rotation = Quaternion.Euler(0f, (float)(rnd.NextDouble() * 360.0), 0f);
            float h0 = Size(go).y;
            if (h0 > 0.0001f) go.transform.localScale *= height / h0;
            Bounds b = GetBounds(go);
            go.transform.position -= new Vector3(0f, b.min.y - c.y, 0f);
        }
    }

    static void SpawnHanging(Transform root, string id, Vector3 c, float atHeight, int count, float minR, float maxR)
    {
        GameObject prefab = AssetDatabase.LoadAssetAtPath<GameObject>(Src + "/" + id + "/" + id + "_1k.fbx");
        if (prefab == null) { Debug.LogWarning("MAPBUILD: missing " + id); return; }
        var rnd = new System.Random(id.Length * 104729 + count);
        for (int i = 0; i < count; i++)
        {
            GameObject go = (GameObject)PrefabUtility.InstantiatePrefab(prefab);
            go.transform.SetParent(root, true);
            double a = rnd.NextDouble() * Math.PI * 2.0;
            double r = minR + rnd.NextDouble() * (maxR - minR);
            go.transform.position = new Vector3(c.x + (float)Math.Cos(a) * (float)r, c.y + atHeight, c.z + (float)Math.Sin(a) * (float)r);
        }
    }

    static Bounds GetBounds(GameObject go)
    {
        var rs = go.GetComponentsInChildren<Renderer>();
        if (rs.Length == 0) return new Bounds(go.transform.position, Vector3.one);
        Bounds b = rs[0].bounds;
        for (int i = 1; i < rs.Length; i++) b.Encapsulate(rs[i].bounds);
        return b;
    }

    static Vector3 Size(GameObject go) { return GetBounds(go).size; }

    static Material MakeMaterial(string name, string texPath, Vector2 tiling, float smoothness, float metallic)
    {
        if (!Directory.Exists(MatDir)) Directory.CreateDirectory(MatDir);
        string path = MatDir + "/" + name + ".mat";
        if (File.Exists(path)) AssetDatabase.DeleteAsset(path);
        Shader sh = Shader.Find("Standard");
        if (sh == null) sh = Shader.Find("Universal Render Pipeline/Lit");
        var m = new Material(sh);
        m.name = name;
        var t = AssetDatabase.LoadAssetAtPath<Texture2D>(texPath);
        if (t != null) { m.mainTexture = t; m.mainTextureScale = tiling; }
        if (m.HasProperty("_Glossiness")) m.SetFloat("_Glossiness", smoothness);
        if (m.HasProperty("_Metallic")) m.SetFloat("_Metallic", metallic);
        AssetDatabase.CreateAsset(m, path);
        return AssetDatabase.LoadAssetAtPath<Material>(path);
    }
}
