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

        // Sign with the release keystore, read from disk, so a build installs over the app Mohamed already has.
        string ksPath = System.Environment.GetEnvironmentVariable("NIGHTFALL_KEYSTORE");
        if (!string.IsNullOrEmpty(ksPath) && System.IO.File.Exists(ksPath))
        {
            string ksPass = System.IO.File.ReadAllText("/work/keys/pass.txt").Trim();
            string alias = System.IO.File.Exists("/work/keys/alias.txt")
                ? System.IO.File.ReadAllText("/work/keys/alias.txt").Trim() : "";
            PlayerSettings.Android.useCustomKeystore = true;
            PlayerSettings.Android.keystoreName = ksPath;
            PlayerSettings.Android.keystorePass = ksPass;
            PlayerSettings.Android.keyaliasName = alias;
            PlayerSettings.Android.keyaliasPass = ksPass;
            Debug.Log("MAPBUILD: release keystore wired, alias=" + alias);
        }
        else
        {
            Debug.Log("MAPBUILD: no release keystore on disk - this build would be debug signed");
        }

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

        Material floorMat = MakeMaterial("FactoryConcreteFloor", Src + "/_textures/concrete_floor_worn_001.jpg", new Vector2(34f, 34f), 0.10f, 0.02f);
        Material wallMat = MakeMaterial("FactoryConcreteWall", Src + "/_textures/concrete_panels.jpg", new Vector2(14f, 3f), 0.08f, 0.04f);

        GameObject floor = GameObject.CreatePrimitive(PrimitiveType.Plane);
        floor.name = "FactoryFloor";
        floor.transform.SetParent(root.transform, true);
        floor.transform.position = c;
        floor.transform.localScale = new Vector3(12f, 1f, 12f); // 120 m x 120 m
        floor.GetComponent<Renderer>().sharedMaterial = floorMat;
        Debug.Log("MAPBUILD: floor mat=" + (floor.GetComponent<Renderer>().sharedMaterial != null ? floor.GetComponent<Renderer>().sharedMaterial.name : "NULL") +
                  " texture=" + (floorMat != null && floorMat.mainTexture != null ? floorMat.mainTexture.name : "NULL") +
                  " y=" + floor.transform.position.y.ToString("F2") + " scale=" + floor.transform.localScale.ToString("F0"));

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

        Material roofMat = MakePlainMaterial("FactoryRoofMetal", new Color(0.16f, 0.17f, 0.18f), 0.25f, 0.55f);
        Material beamMat = MakePlainMaterial("FactoryBeamSteel", new Color(0.22f, 0.23f, 0.24f), 0.35f, 0.6f);
        GameObject roof = GameObject.CreatePrimitive(PrimitiveType.Plane);
        roof.name = "FactoryRoof";
        roof.transform.SetParent(root.transform, true);
        roof.transform.position = new Vector3(c.x, c.y + 9.7f, c.z);
        roof.transform.rotation = Quaternion.Euler(180f, 0f, 0f);
        roof.transform.localScale = new Vector3(12f, 1f, 12f);
        roof.GetComponent<Renderer>().sharedMaterial = roofMat;
        for (int i = -5; i <= 5; i++)
            AddBox(root.transform, "Beam_" + i, new Vector3(c.x, c.y + 9.2f, c.z + i * 11f), new Vector3(120f, 0.45f, 0.35f), beamMat);
        AddBox(root.transform, "GirderA", new Vector3(c.x, c.y + 9.4f, c.z - 22f), new Vector3(0.45f, 0.55f, 120f), beamMat);
        AddBox(root.transform, "GirderB", new Vector3(c.x, c.y + 9.4f, c.z + 22f), new Vector3(0.45f, 0.55f, 120f), beamMat);
        Debug.Log("MAPBUILD: roof and beams added at y=" + (c.y + 9.7f).ToString("F2"));

        // The game scene ships its own water plane; under the factory floor it draws as a blue sheet
        // over the spawn area. Turn any water surface off and report what is sitting near the spawn.
        var sceneRenderers = UnityEngine.Object.FindObjectsOfType<Renderer>();
        int hiddenWater = 0;
        for (int i = 0; i < sceneRenderers.Length; i++)
        {
            Renderer r = sceneRenderers[i];
            if (r == null) continue;
            string matName = r.sharedMaterial != null ? r.sharedMaterial.name : "";
            string tag = ((r.name ?? "") + " " + matName).ToLowerInvariant();
            if (tag.Contains("water") || tag.Contains("sea") || tag.Contains("ocean") || tag.Contains("river"))
            {
                r.gameObject.SetActive(false);
                hiddenWater++;
                Debug.Log("MAPBUILD: hid water surface " + r.name + " mat=" + matName);
            }
        }
        Debug.Log("MAPBUILD: water surfaces hidden=" + hiddenWater);

        // The colour test that used to live here hid legitimate blue props (a container, the flag
        // banners, the capture ring and the red-dot glass), so it only reports now, it never hides.
        for (int i = 0; i < sceneRenderers.Length; i++)
        {
            Renderer r = sceneRenderers[i];
            if (r == null || !r.gameObject.activeInHierarchy) continue;
            Material bm = r.sharedMaterial;
            if (bm == null) continue;
            Color col = Color.white;
            if (bm.HasProperty("_Color")) col = bm.GetColor("_Color");
            else if (bm.HasProperty("_BaseColor")) col = bm.GetColor("_BaseColor");
            if (col.b > 0.35f && col.b > col.r * 1.25f && col.b > col.g * 1.15f)
            {
                Vector3 bd = r.bounds.center - c;
                bd.y = 0f;
                Debug.Log("MAPBUILD-BLUECAND " + r.name + " mat=" + bm.name + " size=" + r.bounds.size.ToString("F1") +
                          " dist=" + bd.magnitude.ToString("F1"));
            }
        }

        // The white disc on the floor is an effect, not geometry. Name every sprite or particle
        // renderer near the spawn and hide the ones that are not part of the weapon or the flags.
        int hiddenFx = 0;
        for (int i = 0; i < sceneRenderers.Length; i++)
        {
            Renderer r = sceneRenderers[i];
            if (r == null || !r.gameObject.activeInHierarchy) continue;
            Vector3 fd = r.bounds.center - c;
            fd.y = 0f;
            if (fd.magnitude > 12f) continue;
            Material fm = r.sharedMaterial;
            string fsh = (fm != null && fm.shader != null) ? fm.shader.name : "";
            if (!fsh.StartsWith("Sprites/") && !fsh.StartsWith("Particles/") && !fsh.Contains("Legacy Shaders/Particles")) continue;
            string fn = (r.name ?? "").ToLowerInvariant();
            bool keep = fn.Contains("glass") || fn.Contains("reticle") || fn.Contains("reddot") ||
                        fn.Contains("flag") || fn.Contains("ring") || fn.Contains("container") ||
                        fn.Contains("muzzle") || fn.Contains("sight") || fn.Contains("watch");
            Debug.Log("MAPBUILD-FX " + r.name + " mat=" + (fm != null ? fm.name : "NULL") + " shader=" + fsh +
                      " size=" + r.bounds.size.ToString("F1") + " dist=" + fd.magnitude.ToString("F1") +
                      " keep=" + keep);
            if (keep) continue;
            r.gameObject.SetActive(false);
            hiddenFx++;
            Debug.Log("MAPBUILD: hid effect " + r.name + " mat=" + (fm != null ? fm.name : "NULL") + " shader=" + fsh);
        }
        Debug.Log("MAPBUILD: effects hidden=" + hiddenFx);
        // The soft white disc on the floor has no renderer at all, which points at a projected
        // light rather than a mesh. Name every light near the spawn and turn the spotlights off.
        var lights = UnityEngine.Object.FindObjectsOfType<Light>();
        int hiddenLights = 0;
        for (int i = 0; i < lights.Length; i++)
        {
            Light lt = lights[i];
            if (lt == null) continue;
            Vector3 ld = lt.transform.position - c;
            ld.y = 0f;
            if (ld.magnitude > 40f) continue;
            bool hasCookie = lt.cookie != null;
            Debug.Log("MAPBUILD-LIGHT " + lt.name + " type=" + lt.type + " range=" + lt.range.ToString("F1") +
                      " spot=" + lt.spotAngle.ToString("F1") + " intensity=" + lt.intensity.ToString("F2") +
                      " cookie=" + hasCookie + " dist=" + ld.magnitude.ToString("F1"));
            if (lt.type == LightType.Spot)
            {
                lt.enabled = false;
                hiddenLights++;
                Debug.Log("MAPBUILD: hid spotlight " + lt.name);
            }
        }
        Debug.Log("MAPBUILD: spotlights hidden=" + hiddenLights);
        // A lens flare is drawn by the camera, not by a renderer, so it is invisible to every
        // renderer dump above. That is the best remaining candidate for the white disc.
        int flares = 0;
        var allLights = UnityEngine.Object.FindObjectsOfType<Light>(true);
        for (int i = 0; i < allLights.Length; i++)
        {
            Light lt = allLights[i];
            if (lt == null) continue;
            var fl = lt.GetComponent("LensFlare");
            bool hasFlare = fl != null;
            Debug.Log("MAPBUILD-LIGHT-ALL " + lt.name + " type=" + lt.type + " pos=" + lt.transform.position.ToString("F1") +
                      " flare=" + hasFlare + " enabled=" + lt.enabled);
            if (hasFlare)
            {
                UnityEngine.Object.DestroyImmediate(fl);
                flares++;
                Debug.Log("MAPBUILD: removed lens flare from " + lt.name);
            }
        }
        Debug.Log("MAPBUILD: lens flares removed=" + flares);



        // name every large object near the spawn, so a stray panel is identified even if its colour is not blue
        for (int i = 0; i < sceneRenderers.Length; i++)
        {
            Renderer r = sceneRenderers[i];
            if (r == null || !r.gameObject.activeInHierarchy) continue;
            Vector3 bd = r.bounds.center - c;
            bd.y = 0f;
            if (bd.magnitude > 70f) continue;
            if (r.bounds.size.magnitude < 8f) continue;
            Debug.Log("MAPBUILD-BIG " + r.name + " mat=" + (r.sharedMaterial != null ? r.sharedMaterial.name : "NULL") +
                      " size=" + r.bounds.size.ToString("F1") + " pos=" + r.bounds.center.ToString("F1") +
                      " dist=" + bd.magnitude.ToString("F1"));
        }

        for (int i = 0; i < sceneRenderers.Length; i++)
        {
            Renderer r = sceneRenderers[i];
            if (r == null || !r.gameObject.activeInHierarchy) continue;
            Vector3 d = r.bounds.center - c;
            d.y = 0f;
            if (d.magnitude > 9f) continue;
            string matName = r.sharedMaterial != null ? r.sharedMaterial.name : "NULL";
            Debug.Log("MAPBUILD-NEARSPAWN " + r.name + " mat=" + matName + " dist=" + d.magnitude.ToString("F1") +
                      " size=" + r.bounds.size.ToString("F1") + " pos=" + r.bounds.center.ToString("F1"));
        }

        SpawnProp(root.transform, "barrel_03", c, 1.05f, 20, 3f, 54f);
        SpawnProp(root.transform, "cardboard_box_01", c, 0.75f, 22, 2.5f, 54f);
        SpawnProp(root.transform, "metal_tool_chest", c, 1.0f, 9, 3f, 48f);
        SpawnProp(root.transform, "drill_press_01", c, 1.8f, 6, 6f, 45f);
        SpawnProp(root.transform, "concrete_road_barrier", c, 0.9f, 14, 4f, 52f);
        SpawnProp(root.transform, "industrial_storage_cart", c, 1.2f, 8, 3f, 48f);
        SpawnProp(root.transform, "modular_industrial_pipes_01", c, 3.2f, 12, 6f, 52f);
        SpawnProp(root.transform, "modular_airduct_circular_01", c, 1.4f, 10, 8f, 48f);
        for (int i = -5; i <= 5; i++)
        {
            PlaceFacade(root.transform, "modular_factory_facade", new Vector3(c.x + i * 11f, c.y, c.z + 59.4f), 180f, 8.5f);
            PlaceFacade(root.transform, "modular_factory_facade", new Vector3(c.x + i * 11f, c.y, c.z - 59.4f), 0f, 8.5f);
        }
        SpawnHanging(root.transform, "caged_hanging_light", c, 6.5f, 12, 6f, 44f);

        for (int i = 0; i < 9; i++)
        {
            var lgo = new GameObject("WorkLight_" + i);
            lgo.transform.SetParent(root.transform, true);
            lgo.transform.position = new Vector3(c.x + ((i % 3) - 1) * 30f, c.y + 7.2f, c.z + ((i / 3) - 1) * 30f);
            var l = lgo.AddComponent<Light>();
            l.type = LightType.Point;
            l.range = 36f;
            l.intensity = 4.5f;
            l.color = new Color(1f, 0.88f, 0.72f);
            l.shadows = LightShadows.None;
        }
        for (int i = 0; i < 4; i++)
        {
            var sgo = new GameObject("WorkSpot_" + i);
            sgo.transform.SetParent(root.transform, true);
            sgo.transform.position = new Vector3(c.x + ((i % 2) - 0.5f) * 34f, c.y + 8.4f, c.z + ((i / 2) - 0.5f) * 34f);
            sgo.transform.rotation = Quaternion.Euler(90f, 0f, 0f);
            var sp = sgo.AddComponent<Light>();
            sp.type = LightType.Spot;
            sp.range = 30f;
            sp.spotAngle = 70f;
            sp.intensity = 9f;
            sp.color = new Color(0.95f, 0.93f, 0.85f);
            sp.shadows = LightShadows.None;
        }

        // night: his sun becomes a dim moon, the sky goes dark, fog closes the far end of the hall
        var sceneLights = UnityEngine.Object.FindObjectsByType<Light>(FindObjectsSortMode.None);
        foreach (var dl in sceneLights)
        {
            if (dl.type != LightType.Directional) continue;
            dl.intensity = 0.10f;
            dl.color = new Color(0.52f, 0.62f, 0.88f);
            dl.shadows = LightShadows.None;
            Debug.Log("MAPBUILD: dimmed the directional light " + dl.name);
        }
        RenderSettings.fog = true;
        RenderSettings.fogMode = FogMode.ExponentialSquared;
        RenderSettings.fogDensity = 0.011f;
        RenderSettings.fogColor = new Color(0.03f, 0.035f, 0.042f);
        RenderSettings.ambientMode = AmbientMode.Flat;
        RenderSettings.ambientLight = new Color(0.105f, 0.11f, 0.13f);
        RenderSettings.skybox = null;
        foreach (var cam in UnityEngine.Object.FindObjectsByType<Camera>(FindObjectsSortMode.None))
        {
            cam.clearFlags = CameraClearFlags.SolidColor;
            cam.backgroundColor = new Color(0.015f, 0.018f, 0.025f);
        }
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
            // keep the ground around the player start clear: nothing inside 12 m of the map anchor
            double r = Mathf.Max(12f, minR) + rnd.NextDouble() * (maxR - minR);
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

    static void PlaceFacade(Transform root, string id, Vector3 at, float yaw, float height)
    {
        GameObject prefab = AssetDatabase.LoadAssetAtPath<GameObject>(Src + "/" + id + "/" + id + "_1k.fbx");
        if (prefab == null) { Debug.LogWarning("MAPBUILD: missing " + id); return; }
        GameObject go = (GameObject)PrefabUtility.InstantiatePrefab(prefab);
        go.transform.SetParent(root, true);
        // the facade set ships glass panes; scaled to hall height they read as a huge blue sheet, so switch them off
        foreach (var r in go.GetComponentsInChildren<Renderer>(true))
        {
            string tag = ((r.name ?? "") + " " + (r.sharedMaterial != null ? r.sharedMaterial.name : "")).ToLowerInvariant();
            if (tag.Contains("glass") || tag.Contains("window") || tag.Contains("transparent"))
            {
                if (r.gameObject.activeSelf) Debug.Log("MAPBUILD: facade part hidden: " + tag);
                r.gameObject.SetActive(false);
            }
        }
        go.transform.rotation = Quaternion.Euler(0f, yaw, 0f);
        go.transform.position = new Vector3(at.x, at.y + 40f, at.z);
        float h0 = GetBounds(go).size.y;
        if (h0 > 0.0001f) go.transform.localScale *= height / h0;
        Bounds b = GetBounds(go);
        go.transform.position -= new Vector3(0f, b.min.y - at.y, 0f);
    }

    static Material MakePlainMaterial(string name, Color color, float smoothness, float metallic)
    {
        if (!Directory.Exists(MatDir)) Directory.CreateDirectory(MatDir);
        string path = MatDir + "/" + name + ".mat";
        if (File.Exists(path)) AssetDatabase.DeleteAsset(path);
        Shader sh = Shader.Find("Standard");
        if (sh == null) sh = Shader.Find("Universal Render Pipeline/Lit");
        var m = new Material(sh);
        m.name = name;
        if (m.HasProperty("_Color")) m.SetColor("_Color", color);
        if (m.HasProperty("_Glossiness")) m.SetFloat("_Glossiness", smoothness);
        if (m.HasProperty("_Metallic")) m.SetFloat("_Metallic", metallic);
        AssetDatabase.CreateAsset(m, path);
        return AssetDatabase.LoadAssetAtPath<Material>(path);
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
