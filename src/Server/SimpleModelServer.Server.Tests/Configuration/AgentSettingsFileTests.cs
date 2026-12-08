using System.Text.Json.Nodes;
using SimpleModelServer.Server.Configuration;
using Xunit;

namespace SimpleModelServer.Server.Tests;

/// <summary>
/// Tests for <see cref="AgentSettingsFile"/>: an agent update is written to the config file,
/// other sections are kept, and a missing file is not created from nothing.
/// </summary>
public class AgentSettingsFileTests : IDisposable
{
	private readonly string _dir = Path.Combine(AppContext.BaseDirectory, "agent-settings-tests", Guid.NewGuid().ToString("N"));

	public AgentSettingsFileTests()
	{
		Directory.CreateDirectory(_dir);
	}

	public void Dispose()
	{
		Directory.Delete(_dir, recursive: true);
	}

	[Fact]
	public void SetField_writes_value_to_config_file_and_keeps_other_sections()
	{
		// Arrange
		string path = Path.Combine(_dir, "SimpleModelServer.config.json");
		File.WriteAllText(path, """
			{
			  "global": { "defaultAgentType": "ask" },
			  "agents": { "code": { "systemPrompt": "old", "temperature": 0.2 } }
			}
			""");
		var file = new AgentSettingsFile(path);

		// Act
		file.SetField("code", "systemPrompt", "new prompt");

		// Assert
		JsonObject root = JsonNode.Parse(File.ReadAllText(path))!.AsObject();
		Assert.Equal("new prompt", root["agents"]!["code"]!["systemPrompt"]!.GetValue<string>());
		Assert.Equal(0.2, root["agents"]!["code"]!["temperature"]!.GetValue<double>());
		Assert.Equal("ask", root["global"]!["defaultAgentType"]!.GetValue<string>());
	}

	[Fact]
	public void SetField_creates_agent_section_when_missing()
	{
		// Arrange
		string path = Path.Combine(_dir, "SimpleModelServer.config.json");
		File.WriteAllText(path, "{}");
		var file = new AgentSettingsFile(path);

		// Act
		file.SetField("debug", "temperature", 0.5);

		// Assert
		JsonObject root = JsonNode.Parse(File.ReadAllText(path))!.AsObject();
		Assert.Equal(0.5, root["agents"]!["debug"]!["temperature"]!.GetValue<double>());
	}

	[Fact]
	public void SetField_throws_when_file_is_missing()
	{
		// Arrange
		var file = new AgentSettingsFile(Path.Combine(_dir, "absent.json"));

		// Act & Assert
		Assert.Throws<FileNotFoundException>(() => file.SetField("code", "systemPrompt", "x"));
	}
}
