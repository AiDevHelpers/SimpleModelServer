using System.Text.Json;
using System.Text.Json.Nodes;

namespace SimpleModelServer.Server.Configuration;

/// <summary>
///     Writes one agent field into the config file's "agents" section, so an update made through
///     the admin endpoint survives a restart. Other sections of the file are kept as they are.
/// </summary>
public sealed class AgentSettingsFile
{
	private static readonly JsonSerializerOptions WriteOptions = new() { WriteIndented = true };

	private readonly string _path;

	public AgentSettingsFile(string path)
	{
		_path = path ?? throw new ArgumentNullException(nameof(path));
	}

	/// <summary>
	///     Sets agents.&lt;agentName&gt;.&lt;fieldName&gt; to <paramref name="value" /> and rewrites the file.
	///     Throws <see cref="FileNotFoundException" /> when the file does not exist.
	/// </summary>
	public void SetField(string agentName, string fieldName, object? value)
	{
		if (!File.Exists(_path))
		{
			throw new FileNotFoundException("Config file not found.", _path);
		}

		JsonObject root = JsonNode.Parse(File.ReadAllText(_path))?.AsObject() ?? new JsonObject();

		if (root["agents"] is not JsonObject agents)
		{
			agents = new JsonObject();
			root["agents"] = agents;
		}

		if (agents[agentName] is not JsonObject agent)
		{
			agent = new JsonObject();
			agents[agentName] = agent;
		}

		agent[fieldName] = JsonSerializer.SerializeToNode(value);

		string tempPath = _path + ".tmp";
		File.WriteAllText(tempPath, root.ToJsonString(WriteOptions));
		File.Move(tempPath, _path, overwrite: true);
	}
}
