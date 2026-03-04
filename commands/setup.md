# /moosestack:setup

Guide the user through setting up a new MooseStack project. Follow these steps in order:

## Step 1: Create a 514 Hosting Account

Ask the user to open the following URL in their browser and create an account:

https://fiveonefour.boreal.cloud/sign-up

Wait for the user to confirm they have created their account before proceeding.

## Step 2: Scaffold a New Project

Run `moose init` and let the user pick a template. If they have no preference, suggest the default TypeScript template:

```
moose init my-moose-app --language typescript
```

Then `cd` into the new project directory.

## Step 3: Start Local Development

Run the local dev server:

```
moose dev
```

This starts the Moose local development environment including the MooseDev MCP server.

## Step 4: Verify MCP Connection

Confirm the MooseDev MCP server is accessible by checking that the `moose-dev` MCP at `http://localhost:4000/mcp` is responding. You can do this by listing available MCP tools.

Once all steps are complete, let the user know they are ready to build with MooseStack.
