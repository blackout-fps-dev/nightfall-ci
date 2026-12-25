using System.Collections.Generic;
using System.Text;
using UnityEditor;
using UnityEditor.SceneManagement;
using UnityEngine;
using UnityEngine.SceneManagement;

// Dumps what the scene builder actually produced, so the map can be placed against real numbers.
public static class SceneProbe
{
    const string ScenePath = "Assets/BattlefieldFPS/Scenes/ConquestDesert.unity";

    public static void Dump()
    {
        var scene = SceneManager.GetActiveScene();
        if (scene.path != ScenePath)
        {
            if (!System.IO.File.Exists(ScenePath))
            {
                Debug.LogError("NIGHTFALL-PROBE: " + ScenePath + " does not exist");
                return;
            }
            scene = EditorSceneManager.OpenScene(ScenePath, OpenSceneMode.Single);
            Debug.Log("NIGHTFALL-PROBE: opened " + ScenePath);
        }
        if (!scene.IsValid() || string.IsNullOrEmpty(scene.path))
        {
            Debug.LogError("NIGHTFALL-PROBE: no active scene on disk");
            return;
        }
        var sb = new StringBuilder();
        sb.AppendLine("NIGHTFALL-PROBE: scene=" + scene.path + " roots=" + scene.rootCount);
        foreach (var go in scene.GetRootGameObjects())
            Walk(go.transform, 0, sb);
        var cam = Camera.main;
        if (cam != null)
            sb.AppendLine("NIGHTFALL-PROBE: main camera " + cam.name + " pos=" + cam.transform.position +
                          " near=" + cam.nearClipPlane + " far=" + cam.farClipPlane + " fov=" + cam.fieldOfView);
        var lights = Object.FindObjectsByType<Light>(FindObjectsSortMode.None);
        sb.AppendLine("NIGHTFALL-PROBE: lights=" + lights.Length);
        foreach (var l in lights)
            sb.AppendLine("NIGHTFALL-PROBE: light " + l.name + " type=" + l.type + " intensity=" + l.intensity +
                          " shadows=" + l.shadows + " pos=" + l.transform.position);
        Debug.Log(sb.ToString());
    }

    static void Walk(Transform t, int depth, StringBuilder sb)
    {
        var go = t.gameObject;
        var r = go.GetComponent<Renderer>();
        string extra = "";
        if (r != null) extra += " bounds=" + r.bounds.size.ToString("F1") + " center=" + r.bounds.center.ToString("F1") + " mat=" + (r.sharedMaterial != null ? r.sharedMaterial.name : "null");
        sb.AppendLine("NIGHTFALL-PROBE: " + new string(' ', depth * 2) + go.name + " tag=" + go.tag + " active=" + go.activeSelf +
                      " pos=" + t.position.ToString("F2") + extra +
                      " comps=" + string.Join(",", System.Array.ConvertAll(go.GetComponents<Component>(), c => c == null ? "null" : c.GetType().Name)));
        foreach (Transform c in t) Walk(c, depth + 1, sb);
    }
}
